defmodule Console.JWT.Salt do
  @moduledoc """
  Hardens user jwts against forgery with a leaked signing secret.

  A random, high entropy salt is generated once and stored (encrypted) in the db.  User jwts carry a `plrl.salt` claim
  of `hex(sha256("{user_id}:{salt}"))`, and are only accepted if it matches, so a forger needs the db (and its
  encryption key) on top of the signing secret.  KAS fetches the salt over the `GetJwtSalt` grpc call.

  The salt never changes, so it's read once per node and kept in `:persistent_term`.
  """
  alias Console.Repo
  alias Console.Schema.JwtSalt

  @claim "plrl.salt"
  @cache_key {__MODULE__, :salt}

  @spec claim_name() :: binary
  def claim_name(), do: @claim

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

  @doc "the `plrl.salt` claim value for a user id"
  @spec compute(binary) :: binary
  def compute(user_id) when is_binary(user_id), do: compute(user_id, salt())

  @spec compute(binary, binary) :: binary
  def compute(user_id, salt) when is_binary(user_id) and is_binary(salt),
    do: Base.encode16(:crypto.hash(:sha256, "#{user_id}:#{salt}"), case: :lower)

  @doc "adds the salt claim for `user_id` to `claims`"
  @spec add(map, binary) :: map
  def add(claims, user_id), do: Map.put(claims, @claim, compute(user_id))

  @doc "validates the salt claim of a user jwt, any claims which aren't for a user are passed through untouched"
  @spec verify(map) :: {:ok, map} | {:error, :invalid_salt}
  def verify(%{"sub" => "user:" <> id, @claim => actual} = claims) when is_binary(actual) do
    case Plug.Crypto.secure_compare(compute(id), actual) do
      true -> {:ok, claims}
      false -> {:error, :invalid_salt}
    end
  end
  def verify(%{"sub" => "user:" <> _}), do: {:error, :invalid_salt}
  def verify(claims), do: {:ok, claims}
end
