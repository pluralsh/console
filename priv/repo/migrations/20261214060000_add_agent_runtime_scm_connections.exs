defmodule Console.Repo.Migrations.AddAgentRuntimeScmConnections do
  use Ecto.Migration

  def change do
    create table(:agent_runtime_scm_connections, primary_key: false) do
      add :id,            :uuid, primary_key: true
      add :runtime_id,    references(:agent_runtimes, type: :uuid, on_delete: :delete_all), null: false
      add :connection_id, references(:scm_connections, type: :uuid, on_delete: :delete_all), null: false
      add :position,      :integer, null: false

      timestamps()
    end

    create index(:agent_runtime_scm_connections, [:runtime_id])
    create index(:agent_runtime_scm_connections, [:connection_id])
  end
end
