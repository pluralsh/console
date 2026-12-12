defmodule Console.Repo.Migrations.AddMgmtFederatedCredentials do
  use Ecto.Migration

  def change do
    alter table(:federated_credentials) do
      add :mgmt,            :boolean, default: false, null: false
      add :jwks_source,     :integer, default: 0, null: false
      add :jwks,            {:array, :map}
      add :jwks_fetched_at, :utc_datetime_usec
    end

    # a console has exactly one management cluster credential
    create unique_index(:federated_credentials, [:mgmt], where: "mgmt", name: :federated_credentials_mgmt_index)
  end
end
