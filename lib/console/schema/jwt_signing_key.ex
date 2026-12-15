defmodule Console.Schema.JwtSigningKey do
  @moduledoc """
  An RS256 key the console signs its jwts with, see `Console.JWT.Keys`.  The private JWK is encrypted at rest, and dropped
  when the key retires, so a leak of the database can only ever yield the key signing now.

  Keys move `pending` (published in the JWKS so verifiers have it, not yet signing) -> `active` (signing) -> `retired`
  (published until every jwt it signed has expired, never signing) -> `revoked` (never published again, for an emergency
  rotation).
  """
  use Console.Schema.Base
  alias Console.Schema.EncryptedString

  defenum State, pending: 0, active: 1, retired: 2, revoked: 3

  schema "jwt_signing_keys" do
    field :kid,          :string
    field :private_jwk,  EncryptedString
    field :public_jwk,   :map
    field :state,        State, default: :pending
    field :activated_at, :utc_datetime_usec
    field :retired_at,   :utc_datetime_usec
    field :expires_at,   :utc_datetime_usec

    timestamps()
  end

  @doc "A fresh RSA key, as changeset attributes"
  @spec generate(pos_integer) :: map
  def generate(bits \\ 2048) do
    jwk = JOSE.JWK.generate_key({:rsa, bits})
    kid = Console.rand_alphanum(24)
    meta = %{"kid" => kid, "alg" => "RS256", "use" => "sig"}
    {_, private} = JOSE.JWK.to_map(jwk)
    {_, public} = JOSE.JWK.to_public_map(jwk)
    %{kid: kid, private_jwk: Jason.encode!(Map.merge(private, meta)), public_jwk: Map.merge(public, meta)}
  end

  @doc "The private key, which carries its `kid` so what it signs does"
  @spec private(t) :: JOSE.JWK.t | nil
  def private(%__MODULE__{private_jwk: private}) when is_binary(private), do: private |> Jason.decode!() |> JOSE.JWK.from_map()
  def private(_), do: nil

  @spec public(t) :: JOSE.JWK.t
  def public(%__MODULE__{public_jwk: public}), do: JOSE.JWK.from_map(public)

  def for_states(query \\ __MODULE__, states) do
    from(k in query, where: k.state in ^states)
  end

  @doc "Keys served in the JWKS: pending and active ones, and retired ones whose jwts may still be live"
  def published(query \\ __MODULE__) do
    now = DateTime.utc_now()
    from(k in query,
      where: k.state in ^[:pending, :active] or (k.state == ^:retired and (is_nil(k.expires_at) or k.expires_at > ^now))
    )
  end

  def expired(query \\ __MODULE__) do
    now = DateTime.utc_now()
    from(k in query, where: k.state in ^[:retired, :revoked] and k.expires_at <= ^now)
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :inserted_at]) do
    from(k in query, order_by: ^order)
  end

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(kid private_jwk public_jwk state activated_at retired_at expires_at)a)
    |> validate_required(~w(kid public_jwk state)a)
    |> unique_constraint(:kid)
  end
end
