defmodule Console.Repo.Migrations.AddDevboxAgentRunner do
  use Ecto.Migration

  def change do
    alter table(:agent_runtimes) do
      add :runner_type, :integer, null: false, default: 0
      add :devbox_id, references(:devboxes, type: :uuid, on_delete: :restrict)
      add :snapshot_id, references(:devbox_snapshots, type: :uuid, on_delete: :restrict)
    end

    alter table(:agent_runs) do
      add :runner_type, :integer, null: false, default: 0
      add :devbox_instance_id, references(:devbox_instances, type: :uuid, on_delete: :nilify_all)
      add :devbox_instance_session_id, references(:devbox_instance_sessions, type: :uuid, on_delete: :nilify_all)
    end

    create unique_index(:agent_runs, [:devbox_instance_id], where: "devbox_instance_id IS NOT NULL")
    create unique_index(:agent_runs, [:devbox_instance_session_id], where: "devbox_instance_session_id IS NOT NULL")

    create table(:agent_run_devbox_turns, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :agent_run_id, references(:agent_runs, type: :uuid, on_delete: :delete_all), null: false
      add :key, :string, null: false
      add :prompt, :text, null: false
      add :state, :string, default: "pending", null: false
      add :error, :text
      timestamps()
    end
    create unique_index(:agent_run_devbox_turns, [:agent_run_id, :key])
  end
end
