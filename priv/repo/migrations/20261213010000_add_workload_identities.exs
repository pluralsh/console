defmodule Console.Repo.Migrations.AddWorkloadIdentities do
  use Ecto.Migration

  def change do
    create table(:workload_identities, primary_key: false) do
      add :id,              :uuid, primary_key: true
      add :cluster_id,      references(:clusters, type: :uuid, on_delete: :delete_all), null: false
      add :kind,            :string, null: false
      # the run's id, or the cluster's for the devbox gateway
      add :ref_id,          :uuid, null: false
      add :namespace,       :string, null: false
      add :service_account, :string, null: false
      add :pod_name,        :string
      add :pod_prefix,      :string

      timestamps()
    end

    create unique_index(:workload_identities, [:kind, :ref_id])
    create index(:workload_identities, [:cluster_id])
    create index(:workload_identities, [:updated_at])
  end
end
