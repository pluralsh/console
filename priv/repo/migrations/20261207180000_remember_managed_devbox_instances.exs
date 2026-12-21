defmodule Console.Repo.Migrations.RememberManagedDevboxInstances do
  use Ecto.Migration

  def up do
    alter table(:devbox_instances) do
      # Keep the origin after the AgentRun is pruned. A foreign key with ON DELETE SET NULL
      # would turn an orphaned managed devbox into an ordinary one.
      add :managed_run_id, :uuid
    end

    # Runs record it themselves (`Console.Devboxes.AgentRuns.bind_instance/1`), with no triggers: the console runs on
    # postgres-compatible dbs without plpgsql.
    execute """
    UPDATE devbox_instances AS i SET managed_run_id = r.id
    FROM agent_runs AS r WHERE r.runner_type = 1 AND r.devbox_instance_id = i.id
    """
  end

  def down do
    alter table(:devbox_instances), do: remove(:managed_run_id)
  end
end
