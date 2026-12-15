defmodule Console.JWT.SecretFetcher do
  @moduledoc """
  How `Console.Guardian` finds the key to sign and verify with: the asymmetric ones of `Console.JWT.Keys`, by the `kid`
  in a jwt's header, and for a jwt the console signed before them, which has none, the HMAC secret, while that is still
  accepted.

  Guardian hands over the header's fields without its algorithm, so what picks the key is the `kid`.  It can't be made to
  pick the wrong kind: the algorithms allowed are `RS256` and `HS512`, and `JOSE` only checks one with a key of its kind, so
  an `HS512` jwt naming a `kid` is checked with an RSA key and fails, which is the confusion between public keys and hmac
  secrets that attack relies on.
  """
  use Guardian.Token.Jwt.SecretFetcher
  alias Console.JWT.Keys

  def fetch_signing_secret(_mod, opts) do
    case Keyword.get(opts, :secret) do
      nil -> Keys.signing_jwk()
      secret -> {:ok, secret}
    end
  end

  def fetch_verifying_secret(mod, headers, opts) do
    case Keyword.get(opts, :secret) do
      nil -> verifying_secret(mod, headers)
      secret -> {:ok, secret}
    end
  end

  defp verifying_secret(_, %{"kid" => kid}), do: Keys.verifying_jwk(kid)
  defp verifying_secret(_, _) do
    case Keys.legacy_secret() do
      nil -> {:error, :legacy_tokens_refused}
      secret -> {:ok, secret}
    end
  end
end
