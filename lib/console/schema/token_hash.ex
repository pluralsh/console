defmodule Console.Schema.TokenHash do
  @moduledoc """
  One-way hashing for bearer credentials stored at rest (access tokens, refresh tokens, bootstrap tokens and deploy
  tokens).

  New tokens are stored as `sha256:{hex digest}`, and the plaintext is only ever available on the freshly inserted
  struct (in a virtual field), so it can be handed back to the caller exactly once.  Lookups match either the hash or,
  for rows created before hashing, the legacy plaintext value.
  """
  import Ecto.Query, only: [from: 2]
  import Ecto.Changeset

  @prefix "sha256:"

  @spec hash(binary) :: binary
  def hash(token) when is_binary(token),
    do: @prefix <> Base.encode16(:crypto.hash(:sha256, token), case: :lower)

  @spec hashed?(binary | nil) :: boolean
  def hashed?(@prefix <> _), do: true
  def hashed?(_), do: false

  @doc "The stored form of a token, hashing it unless it already is"
  @spec digest(binary) :: binary
  def digest(@prefix <> _ = hashed), do: hashed
  def digest(token) when is_binary(token), do: hash(token)

  @doc """
  Cache key for a token presented by a client.  It always hashes, so a client presenting a stored hash gets a key
  distinct from the one for its plaintext, and never a cache hit for it.
  """
  @spec cache_key(binary) :: binary
  def cache_key(presented) when is_binary(presented), do: hash(presented)

  @doc "Cache key matching `cache_key/1` of the plaintext for a stored row's token, used to evict cached lookups"
  @spec stored_cache_key(binary) :: binary
  def stored_cache_key(stored) when is_binary(stored), do: digest(stored)

  @doc """
  The stored values a presented token may match.  A presented value that is itself a stored hash is never accepted,
  so a leaked database row can't be replayed as a credential.
  """
  @spec candidates(binary) :: [binary]
  def candidates(@prefix <> _), do: []
  def candidates(token) when is_binary(token), do: [token, hash(token)]
  def candidates(_), do: []

  @doc "Filters `query` to rows whose `token` column matches the presented token (hashed or legacy plaintext)"
  def by_token(query, token, field \\ :token) do
    candidates = candidates(token)
    from(t in query, where: field(t, ^field) in ^candidates)
  end

  @doc """
  Generates a token for `field` on a changeset unless one is already set, storing only its hash.  The plaintext lands
  in the virtual `plain` field so it can be returned to the caller once.  A token which was explicitly provided in
  plaintext is hashed as well, and a provided hash is stored as-is.
  """
  def put_token(cs, field, plain, generator) when is_function(generator, 0) do
    case get_field(cs, field) do
      nil ->
        token = generator.()
        cs
        |> put_change(plain, token)
        |> put_change(field, hash(token))
      token when is_binary(token) -> put_change(cs, field, digest(token))
    end
  end

  @doc "The token to present back to a caller: the plaintext if this struct was just minted, else the stored value"
  def reveal(%{plain_token: plain}) when is_binary(plain), do: plain
  def reveal(%{token: token}), do: token
end
