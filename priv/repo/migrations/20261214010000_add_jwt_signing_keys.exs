defmodule Console.Repo.Migrations.AddJwtSigningKeys do
  use Ecto.Migration

  def change do
    create table(:jwt_signing_keys, primary_key: false) do
      add :id,           :uuid, primary_key: true
      add :kid,          :string, null: false
      # encrypted, and dropped once the key retires so nothing which was signed with it can be forged from a leak
      add :private_jwk,  :binary
      add :public_jwk,   :map, null: false
      add :state,        :integer, null: false, default: 0
      add :activated_at, :utc_datetime_usec
      add :retired_at,   :utc_datetime_usec
      add :expires_at,   :utc_datetime_usec

      timestamps()
    end

    create unique_index(:jwt_signing_keys, [:kid])
    create index(:jwt_signing_keys, [:state])
  end
end
