defmodule Console.JWT.Salt do
  @moduledoc """
  Hardens user jwts against forgery with a leaked signing secret.

  Every release bakes a random, high entropy salt into its config at build time (`config/jwt_salt`, see the
  Dockerfile), which never leaves the console pod (besides to KAS over the `GetJwtSalt` grpc call).  User jwts carry a
  `plrl.salt` claim of `hex(sha256("{user_id}:{salt}"))`, and are only accepted if it matches, so a forger needs both
  the signing secret and the salt.

  If no salt is configured (eg in development) the claim is neither minted nor required.
  """

  @claim "plrl.salt"

  @spec claim_name() :: binary
  def claim_name(), do: @claim

  @doc "the configured salt, or nil if there is none"
  @spec salt() :: binary | nil
  def salt() do
    case Console.conf(:jwt_salt) do
      salt when is_binary(salt) and byte_size(salt) > 0 -> salt
      _ -> nil
    end
  end

  @doc "the `plrl.salt` claim value for a user id, or nil if no salt is configured"
  @spec compute(binary) :: binary | nil
  def compute(user_id) when is_binary(user_id) do
    case salt() do
      salt when is_binary(salt) -> Base.encode16(:crypto.hash(:sha256, "#{user_id}:#{salt}"), case: :lower)
      _ -> nil
    end
  end

  @doc "adds the salt claim for `user_id` to `claims`, a noop if no salt is configured"
  @spec add(map, binary) :: map
  def add(claims, user_id) do
    case compute(user_id) do
      value when is_binary(value) -> Map.put(claims, @claim, value)
      _ -> claims
    end
  end

  @doc "validates the salt claim of a user jwt, any claims which aren't for a user are passed through untouched"
  @spec verify(map) :: {:ok, map} | {:error, :invalid_salt}
  def verify(%{"sub" => "user:" <> id} = claims) do
    case {compute(id), claims} do
      {nil, _} -> {:ok, claims}
      {expected, %{@claim => actual}} when is_binary(actual) ->
        if Plug.Crypto.secure_compare(expected, actual), do: {:ok, claims}, else: {:error, :invalid_salt}
      _ -> {:error, :invalid_salt}
    end
  end
  def verify(claims), do: {:ok, claims}
end
