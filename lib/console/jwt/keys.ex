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
  import Ecto.Query, only: [from: 2]
  require Logger
  alias Console.Repo
  alias Console.Schema.JwtSigningKey

  @rotate_after 7 * 24 * 60 * 60
  @publish_ahead 24 * 60 * 60
  # the longest jwt the console mints, an agent run's, plus clock skew between nodes
  @max_token_ttl 4 * 60 * 60
  @skew 10 * 60
  @reload_interval 5_000
  @cache_key {__MODULE__, :keys}
  @lock 7_464_201_001

  @type error :: {:error, term}

  # -- reading ------------------------------------------------------------------------------------------------------

  @doc "The key to sign with, a JWK carrying its `kid`"
  @spec signing_jwk() :: {:ok, JOSE.JWK.t} | error
  def signing_jwk() do
    case state() do
      %{signing: %JOSE.JWK{} = jwk} -> {:ok, jwk}
      _ -> reload() |> signing()
    end
  end

  defp signing(%{signing: %JOSE.JWK{} = jwk}), do: {:ok, jwk}
  defp signing(_), do: {:error, :no_signing_key}

  @doc "The public key a `kid` names, reloading the keys once if this node hasn't seen it"
  @spec verifying_jwk(binary) :: {:ok, JOSE.JWK.t} | error
  def verifying_jwk(kid) when is_binary(kid) do
    with :error <- fetch_verifying(state(), kid),
         true <- reloadable?(),
         :error <- fetch_verifying(reload(), kid) do
      {:error, :unknown_kid}
    else
      {:ok, _} = ok -> ok
      _ -> {:error, :unknown_kid}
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

    keys =
      JwtSigningKey.published()
      |> JwtSigningKey.ordered()
      |> Repo.all()
      |> Enum.map(& &1.public_jwk)

    %{"keys" => keys}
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

  defp state() do
    case :persistent_term.get(@cache_key, nil) do
      %{loaded_at: at} = state -> if fresh?(at), do: state, else: reload()
      _ -> reload()
    end
  end

  defp fresh?(at), do: cache_ttl() == :infinity or now_ms() - at < cache_ttl()

  @doc "How long a node keeps the keys before reading them again, in milliseconds"
  @spec cache_ttl() :: pos_integer | :infinity
  def cache_ttl(), do: Application.get_env(:console, :jwt_keys_cache_ttl, :timer.seconds(30))

  # a flood of tokens naming keys which don't exist mustn't become a flood of queries
  defp reloadable?() do
    case :persistent_term.get(@cache_key, nil) do
      %{loaded_at: at} -> now_ms() - at >= @reload_interval
      _ -> true
    end
  end

  @doc "Forgets what this node knows, so the next use reads the keys again"
  @spec invalidate() :: :ok
  def invalidate() do
    :persistent_term.erase(@cache_key)
    :ok
  end

  defp reload() do
    keys = load_published()

    keys =
      case Enum.any?(keys, & &1.state == :active) do
        true -> keys
        false -> ensure_active() |> then(fn _ -> load_published() end)
      end

    active =
      keys
      |> Enum.filter(& &1.state == :active)
      |> Enum.sort_by(&(&1.activated_at || &1.inserted_at), {:desc, DateTime})
      |> List.first()

    state = %{
      loaded_at: now_ms(),
      signing: active && JwtSigningKey.private(active),
      verifying: Map.new(keys, &{&1.kid, JwtSigningKey.public(&1)})
    }

    :persistent_term.put(@cache_key, state)
    state
  end

  defp load_published(), do: JwtSigningKey.published() |> Repo.all()

  defp now_ms(), do: System.monotonic_time(:millisecond)

  # the first key, made once however many nodes boot together
  defp ensure_active() do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [@lock])

      case Repo.one(from(k in JwtSigningKey, where: k.state == ^:active, limit: 1)) do
        %JwtSigningKey{} = key -> key
        nil -> create(:active) |> unwrap!()
      end
    end)
  end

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

  defp create(state) do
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
