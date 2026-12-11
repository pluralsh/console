defmodule Console.Schema.JwtSalt do
  use Console.Schema.Base

  @default "default"

  schema "jwt_salts" do
    field :name, :string
    # encrypted at rest, so forging a jwt needs the jwt secret, the db and the encryption key
    field :salt, Console.Schema.EncryptedString

    timestamps()
  end

  def default_name(), do: @default

  def by_name(query \\ __MODULE__, name \\ @default), do: from(s in query, where: s.name == ^name)

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(name)a)
    |> put_new_change(:name, fn -> @default end)
    |> put_new_change(:salt, fn -> Base.encode16(:crypto.strong_rand_bytes(64), case: :lower) end)
    |> unique_constraint(:name)
    |> validate_required(~w(name salt)a)
  end
end
