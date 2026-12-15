defmodule Console.Repo.Migrations.AddClusterFederations do
  use Ecto.Migration

  def change do
    create table(:cluster_federations, primary_key: false) do
      add :id,                 :uuid, primary_key: true
      add :cluster_id,         references(:clusters, type: :uuid, on_delete: :delete_all), null: false
      add :operator_namespace, :string, null: false
      add :operator_sub,       :string, null: false
      add :issuer,             :string
      add :generation,         :bigint, null: false, default: 1
      add :digest,             :string, null: false
      add :trusted_keys,       {:array, :map}, null: false, default: []
      add :operator_keys,      :map, null: false
      add :lease_id,           :string, null: false
      add :lease_expires_at,   :utc_datetime_usec, null: false
      add :recovery,           :integer, null: false, default: 0
      add :pending,            :map

      timestamps()
    end

    create unique_index(:cluster_federations, [:cluster_id])

    alter table(:agent_runtimes) do
      add :target_namespace,       :string
      add :target_service_account, :string
    end
  end
end
