defmodule Console.Repo.Migrations.DropDependencyManagementServices do
  use Ecto.Migration

  def up do
    drop_if_exists table(:dependency_management_services)
  end

  def down do
    create table(:dependency_management_services, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :service_id, references(:services, type: :uuid, on_delete: :delete_all)
      add :connection_id, references(:scm_connections, type: :uuid, on_delete: :delete_all)

      timestamps()
    end

    create index(:dependency_management_services, [:connection_id])
  end
end
