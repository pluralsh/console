defmodule Console.JWT.Keys do
  @moduledoc """
  The asymmetric keys the console signs its jwts with, and publishes the public half of as a JWKS.

  Every jwt carries the `kid` of the RS256 key that signed it.  Verifiers, the console's own nodes and KAS, which reads the
  JWKS over gRPC, pick the key by it, so none of them holds anything that can forge a token.  The private keys live in the
  database, encrypted, and a key's private half is dropped when it retires.

  Rotation is scheduled (`rotate/0`, hourly), after how Kubernetes' issuers handle it, every 7 days:

    * a new key is published as `pending` for a day before it signs anything, so every verifier has it by then;
    * it then becomes the `active` key and the old one `retired`, which stays published until the longest lived jwt the
      console mints has expired, and is then deleted.

  `rotate_now/0` is the emergency path: it revokes every key at once, which invalidates every jwt outstanding.

  Each node keeps the keys in memory for `cache_ttl/0`, reloading sooner for a `kid` it hasn't seen, at most every few
  seconds, so a key published on one node is picked up by the rest without anything to restart.  Tokens signed with the
  console's old HMAC secret are still accepted while that secret is set, see `legacy_secret/0`.
  """
  import Bitwise, only: [<<<: 2]
  require Logger
  alias Console.Repo
  alias Console.JWT.Keys.Store
  alias Console.Schema.JwtSigningKey

  @rotate_after 7 * 24 * 60 * 60
  @publish_ahead 24 * 60 * 60
  # the longest jwt the console mints, a stack run's credentials (Console.Deployments.Stacks.plural_creds/1), which the key
  # that signed it has to stay published for
  @max_token_ttl 12 * 60 * 60
  @skew 10 * 60
  @reload_interval 5_000
  @cache_key {__MODULE__, :keys}
  @clock_key {__MODULE__, :clock}
  @lock 7_464_201_001

  @doc false
  def lock(), do: @lock

  @type error :: {:error, term}

  # -- reading ------------------------------------------------------------------------------------------------------

  @doc "The key to sign with, a JWK carrying its `kid`"
  @spec signing_jwk() :: {:ok, JOSE.JWK.t} | error
  def signing_jwk() do
    case state() do
      %{signing: %JOSE.JWK{} = jwk} -> {:ok, jwk}
      _ -> {:error, :no_signing_key}
    end
  end

  @doc "The public key a `kid` names, reloading the keys once if this node hasn't seen it"
  @spec verifying_jwk(binary) :: {:ok, JOSE.JWK.t} | error
  def verifying_jwk(kid) when is_binary(kid) do
    with :error <- fetch_verifying(state(), kid),
         :error <- fetch_verifying(reload_for_unknown(), kid) do
      {:error, :unknown_kid}
    end
  end
  def verifying_jwk(_), do: {:error, :unknown_kid}

  defp fetch_verifying(%{verifying: keys}, kid), do: Map.fetch(keys, kid)
  defp fetch_verifying(_, _), do: :error

  @doc "The JWKS document: every key a jwt the console minted may still be verified with"
  @spec jwks() :: map
  def jwks() do
    # there is always a key to publish, even before anything has been signed
    _ = state()
    %{"keys" => Enum.map(Store.published(), & &1.public_jwk)}
  end

  @doc """
  The secret jwts were signed with before keys, if they are still accepted: while one is set and `JWT_LEGACY_HMAC` doesn't
  turn it off.  Tokens signed with it only live as long as they were minted for, so once a deploy has gone by it can be.
  """
  @spec legacy_secret() :: binary | nil
  def legacy_secret() do
    secret = Application.get_env(:console, Console.Guardian, [])[:secret_key]

    case Application.get_env(:console, :jwt_legacy_hmac, true) and is_binary(secret) and byte_size(secret) > 0 do
      true -> secret
      false -> nil
    end
  end

  # -- the cache ----------------------------------------------------------------------------------------------------
  #
  # The keys are held in `:persistent_term`, which costs nothing to read and a global garbage collection to write, so it
  # is only written when the keys have actually changed.  The bookkeeping, when they were last read and whether a read is
  # in flight, is in an `:atomics` array beside them, which is cheap to change:
  #
  #   * fresh: served as they are;
  #   * stale: served as they are, and one process reads them again in the background, so a slow or unreachable database
  #     never holds a request up, and the node keeps using the keys it has until a read succeeds;
  #   * not read yet: read by one caller, which every other waits on, rather than all of them reading at once.

  @loading 1
  @attempted_at 2
  @loaded_at 3
  @loading_since 4
  @reloads 5
  @never -(1 <<< 62)
  # a read in flight for longer than this is taken to have died, and another may start
  @stuck_after 30_000
  @cold_wait 5_000
  @cold_poll 20

  @doc "How long a node keeps the keys before reading them again, in milliseconds"
  @spec cache_ttl() :: pos_integer | :infinity
  def cache_ttl(), do: Application.get_env(:console, :jwt_keys_cache_ttl, :timer.seconds(30))

  @doc "Forgets what this node knows, so the next use reads the keys again"
  @spec invalidate() :: :ok
  def invalidate() do
    :persistent_term.erase(@cache_key)
    %{ref: ref} = clock()
    :atomics.put(ref, @loaded_at, @never)
    :atomics.put(ref, @attempted_at, @never)
    :ok
  end

  @doc false
  # how many times this node has read the keys, for tests
  def reloads(), do: :atomics.get(clock().ref, @reloads)

  @doc false
  # the kids this node holds right now, without reading anything, for tests
  def cached_kids() do
    case :persistent_term.get(@cache_key, nil) do
      %{verifying: keys} -> Map.keys(keys)
      _ -> []
    end
  end

  defp state() do
    case :persistent_term.get(@cache_key, nil) do
      nil -> load_cold()
      state ->
        if stale?(), do: refresh_in_background()
        state
    end
  end

  defp stale?() do
    case cache_ttl() do
      :infinity -> false
      ttl -> now() - :atomics.get(clock().ref, @loaded_at) >= ttl
    end
  end

  # nothing to serve yet: one caller reads, the rest wait for it
  defp load_cold() do
    case acquire() do
      true ->
        try do
          read() |> current()
        after
          release()
        end
      false -> await_cold(@cold_wait)
    end
  end

  defp await_cold(left) when left <= 0, do: read() |> current()
  defp await_cold(left) do
    case :persistent_term.get(@cache_key, nil) do
      nil ->
        Process.sleep(@cold_poll)
        await_cold(left - @cold_poll)
      state -> state
    end
  end

  # the keys a node has are served while it reads them again, by one process at a time, and after a read which failed,
  # no more often than it can be retried
  defp refresh_in_background() do
    if (last_read_succeeded?() or retry_allowed?()) and acquire() do
      Task.start(fn ->
        try do
          read()
        after
          release()
        end
      end)
    end
  end

  # a jwt naming a key this node doesn't have: one read, at most every few seconds, so a flood of tokens naming keys
  # which don't exist isn't a flood of queries
  defp reload_for_unknown() do
    if retry_allowed?() and acquire() do
      try do
        read()
      after
        release()
      end
    end

    current(:ok)
  end

  defp current(_), do: :persistent_term.get(@cache_key, nil) || %{}

  defp retry_allowed?(), do: now() - :atomics.get(clock().ref, @attempted_at) >= @reload_interval

  defp last_read_succeeded?() do
    %{ref: ref} = clock()
    :atomics.get(ref, @loaded_at) >= :atomics.get(ref, @attempted_at)
  end

  defp acquire() do
    %{ref: ref} = clock()

    case :atomics.compare_exchange(ref, @loading, 0, 1) do
      :ok ->
        :atomics.put(ref, @loading_since, now())
        true
      _ ->
        # whoever took it died without letting go
        if now() - :atomics.get(ref, @loading_since) > @stuck_after do
          :atomics.put(ref, @loading_since, now())
          true
        else
          false
        end
    end
  end

  defp release(), do: :atomics.put(clock().ref, @loading, 0)

  # reads the keys, and writes them to the cache only if they've changed.  A failure leaves the cache as it was, and is
  # retried no sooner than `@reload_interval`.
  defp read() do
    %{ref: ref} = clock()
    :atomics.put(ref, @attempted_at, now())
    :atomics.add(ref, @reloads, 1)

    try do
      state = build(Store.published_with_active())

      case :persistent_term.get(@cache_key, nil) do
        %{fingerprint: fingerprint} when fingerprint == state.fingerprint -> :ok
        _ -> :persistent_term.put(@cache_key, state)
      end

      :atomics.put(ref, @loaded_at, now())
      :ok
    rescue
      e ->
        Logger.error("could not read the jwt signing keys, keeping the ones this node has: #{Exception.message(e)}")
        {:error, e}
    catch
      :exit, reason ->
        Logger.error("could not read the jwt signing keys, keeping the ones this node has: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp build(keys) do
    active =
      keys
      |> Enum.filter(& &1.state == :active)
      |> Enum.sort_by(&(&1.activated_at || &1.inserted_at), {:desc, DateTime})
      |> List.first()

    %{
      fingerprint: {active && active.kid, keys |> Enum.map(& &1.kid) |> Enum.sort()},
      signing: active && JwtSigningKey.private(active),
      verifying: Map.new(keys, &{&1.kid, JwtSigningKey.public(&1)})
    }
  end

  # the array the cache keeps its bookkeeping in, made once per node.  Times are milliseconds since it was, so they are
  # never negative, whatever the monotonic clock's origin
  defp clock() do
    case :persistent_term.get(@clock_key, nil) do
      %{ref: _} = clock -> clock
      nil ->
        ref = :atomics.new(5, signed: true)
        :atomics.put(ref, @attempted_at, @never)
        :atomics.put(ref, @loaded_at, @never)
        clock = %{ref: ref, base: System.monotonic_time(:millisecond)}
        :persistent_term.put(@clock_key, clock)
        clock
    end
  end

  defp now(), do: System.monotonic_time(:millisecond) - clock().base

  # -- rotating -----------------------------------------------------------------------------------------------------

  @doc """
  One scheduled rotation step:

    * with no active key, creates one;
    * with several (nodes which booted together), keeps the newest;
    * with a pending key published for at least a day, promotes it and retires the active key;
    * otherwise, once the active key is a day short of a week old, publishes a pending key;
    * deletes retired keys no jwt can still need.
  """
  @spec rotate() :: {:ok, atom} | error
  def rotate() do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock])
      now = DateTime.utc_now()

      keys = JwtSigningKey.for_states([:pending, :active]) |> Repo.all()
      pending = Enum.find(keys, & &1.state == :pending)

      active =
        keys
        |> Enum.filter(& &1.state == :active)
        |> Enum.sort_by(&(&1.activated_at || &1.inserted_at), {:desc, DateTime})

      result = step(active, pending, now)
      JwtSigningKey.expired() |> Repo.delete_all()
      result
    end)
    |> tap(fn _ -> invalidate() end)
  end

  defp step([], _, _), do: create(:active) |> unwrap!() |> then(fn _ -> :created end)
  defp step([newest | extras], pending, now) do
    Enum.each(extras, &(retire(&1, now) |> unwrap!()))
    rotation(newest, pending, now)
  end

  defp rotation(active, %JwtSigningKey{} = pending, now) do
    case older_than?(pending.inserted_at, @publish_ahead, now) do
      true ->
        retire(active, now) |> unwrap!()
        pending |> JwtSigningKey.changeset(%{state: :active, activated_at: now}) |> Repo.update() |> unwrap!()
        :promoted
      false -> :waiting
    end
  end
  defp rotation(active, nil, now) do
    case older_than?(active.activated_at || active.inserted_at, @rotate_after - @publish_ahead, now) do
      true -> create(:pending) |> unwrap!() |> then(fn _ -> :published end)
      false -> :current
    end
  end

  @doc """
  Emergency rotation: a new active key, and every other key revoked and unpublished at once, so every jwt minted before
  now stops verifying, on each node as soon as it reloads (`cache_ttl/0`).
  """
  @spec rotate_now() :: {:ok, JwtSigningKey.t} | error
  def rotate_now() do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock])
      now = DateTime.utc_now()

      JwtSigningKey.for_states([:pending, :active, :retired])
      |> Repo.update_all(set: [state: :revoked, retired_at: now, expires_at: now, private_jwk: nil])

      create(:active) |> unwrap!()
    end)
    |> tap(fn _ -> invalidate() end)
  end

  @doc "The scheduled rotation, for the cron"
  @spec rotate_scheduled() :: :ok
  def rotate_scheduled() do
    case rotate() do
      {:ok, step} -> Logger.info("jwt signing keys: #{step}")
      err -> Logger.error("failed to rotate the jwt signing keys: #{inspect(err)}")
    end
  end

  @doc "How long a retired key stays published: the longest a jwt it signed can live"
  @spec retention() :: pos_integer
  def retention(), do: max(guardian_ttl(), @max_token_ttl) + @skew

  defp guardian_ttl() do
    case Application.get_env(:console, Console.Guardian, [])[:ttl] do
      {n, :minutes} -> n * 60
      {n, :hours} -> n * 3600
      {n, :seconds} -> n
      {n, :days} -> n * 86_400
      _ -> 0
    end
  end

  defp retire(%JwtSigningKey{} = key, now) do
    key
    |> JwtSigningKey.changeset(%{
      state: :retired,
      retired_at: now,
      expires_at: DateTime.add(now, retention(), :second),
      private_jwk: nil
    })
    |> Repo.update()
  end

  @doc false
  # a new key, for `Console.JWT.Keys.Store` too
  def create(state) do
    now = DateTime.utc_now()

    %JwtSigningKey{}
    |> JwtSigningKey.changeset(Map.merge(JwtSigningKey.generate(Application.get_env(:console, :jwt_key_bits, 2048)), %{
      state: state,
      activated_at: state == :active && now || nil
    }))
    |> Repo.insert()
  end

  defp older_than?(%DateTime{} = at, secs, now), do: DateTime.diff(now, at, :second) >= secs
  defp older_than?(_, _, _), do: true

  defp unwrap!({:ok, res}), do: res
  defp unwrap!({:error, err}), do: Repo.rollback(err)
end
