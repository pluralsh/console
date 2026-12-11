defmodule Console.JWT.Salt do
  @moduledoc """
  Hardens user jwts against forgery with a leaked signing secret.

  A random, high entropy salt is generated once and stored (encrypted) in the db.  User jwts carry the unix time they
  were minted at as `plrl.ts`, and a `plrl.salt` claim of `hex(sha256("{user_id}:{ts}:{salt}"))`.  They're only
  accepted if it matches and `ts` is recent, so a forger needs the db (and its encryption key) on top of the signing
  secret, and lifting the claims off a leaked jwt only lasts as long as that jwt could have.  KAS fetches the salt over
  the `GetJwtSalt` grpc call.

  The salt never changes, so it's read once per node and kept in `:persistent_term`.
  """
  alias Console.Repo
  alias Console.Schema.JwtSalt

  @claim "plrl.salt"
  @ts_claim "plrl.ts"
  @cache_key {__MODULE__, :salt}
  @max_age 24 * 60 * 60
  # tolerated clock drift between console nodes
  @skew 5 * 60

  @spec claim_name() :: binary
  def claim_name(), do: @claim

  @spec ts_claim_name() :: binary
  def ts_claim_name(), do: @ts_claim

  @doc "the salt, generating and persisting it on first use"
  @spec salt() :: binary
  def salt() do
    case :persistent_term.get(@cache_key, nil) do
      salt when is_binary(salt) -> salt
      nil -> load()
    end
  end

  defp load() do
    # every node races to create the same row, whichever insert wins, everyone reads it back
    %JwtSalt{}
    |> JwtSalt.changeset()
    |> Repo.insert(on_conflict: :nothing, conflict_target: :name)

    %JwtSalt{salt: salt} = Repo.one!(JwtSalt.by_name())
    :persistent_term.put(@cache_key, salt)
    salt
  end

  @doc """
  the `plrl.salt` claim value for a user id at unix time `ts`: `hex(sha256("{user_id}:{ts}:{salt}"))`
  """
  @spec compute(binary, integer) :: binary
  def compute(user_id, ts) when is_binary(user_id) and is_integer(ts), do: compute(user_id, ts, salt())

  @spec compute(binary, integer, binary) :: binary
  def compute(user_id, ts, salt) when is_binary(user_id) and is_integer(ts) and is_binary(salt),
    do: Base.encode16(:crypto.hash(:sha256, "#{user_id}:#{ts}:#{salt}"), case: :lower)

  @doc "adds the `plrl.ts` and `plrl.salt` claims for `user_id` to `claims`"
  @spec add(map, binary) :: map
  def add(claims, user_id) do
    ts = now()
    Map.merge(claims, %{@ts_claim => ts, @claim => compute(user_id, ts)})
  end

  @doc """
  Validates the salt claim of a user jwt, any claims which aren't for a user are passed through untouched.

  The claim is only accepted for a recent `plrl.ts`, and the jwt can't outlive it by more than the longest lifetime
  console mints (`max_age/0`), so a (ts, salt) pair lifted from a leaked jwt can't be used to forge long-lived tokens.
  """
  @spec verify(map) :: {:ok, map} | {:error, :invalid_salt}
  def verify(%{"sub" => "user:" <> id, @ts_claim => ts, @claim => actual} = claims)
      when is_integer(ts) and is_binary(actual) do
    with true <- fresh?(ts, Map.get(claims, "exp")),
         true <- Plug.Crypto.secure_compare(compute(id, ts), actual) do
      {:ok, claims}
    else
      _ -> {:error, :invalid_salt}
    end
  end
  def verify(%{"sub" => "user:" <> _}), do: {:error, :invalid_salt}
  def verify(claims), do: {:ok, claims}

  @doc "the longest lifetime of a user jwt console mints (stack run tokens), in seconds"
  @spec max_age() :: integer
  def max_age(), do: @max_age

  defp fresh?(ts, exp) do
    now = now()
    ts <= now + @skew and now - ts <= @max_age + @skew and valid_exp?(ts, exp)
  end

  defp valid_exp?(ts, exp) when is_integer(exp), do: exp <= ts + @max_age + @skew
  defp valid_exp?(_, _), do: true

  defp now(), do: System.system_time(:second)
end
