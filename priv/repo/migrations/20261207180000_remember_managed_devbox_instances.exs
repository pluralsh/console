defmodule Console.Repo.Migrations.RememberManagedDevboxInstances do
  use Ecto.Migration

  def up do
    alter table(:devbox_instances) do
      # Keep the origin after the AgentRun is pruned. A foreign key with ON DELETE SET NULL
      # would turn an orphaned managed devbox into an ordinary one.
      add :managed_run_id, :uuid
    end

    # Older Console replicas can continue admitting runs during a rolling upgrade. Both
    # their inserts and ours stamp the instance before either row becomes visible.
    execute """
    CREATE FUNCTION bind_devbox_to_agent_run() RETURNS trigger AS $$
    BEGIN
      UPDATE devbox_instances SET managed_run_id = NEW.id
      WHERE id = NEW.devbox_instance_id AND (managed_run_id IS NULL OR managed_run_id = NEW.id);
      IF NOT FOUND THEN
        RAISE EXCEPTION 'a managed devbox cannot be rebound to a different run';
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER bind_devbox_to_agent_run
    AFTER INSERT OR UPDATE OF runner_type, devbox_instance_id ON agent_runs
    FOR EACH ROW WHEN (NEW.runner_type = 1 AND NEW.devbox_instance_id IS NOT NULL)
    EXECUTE FUNCTION bind_devbox_to_agent_run()
    """

    execute """
    UPDATE devbox_instances AS i SET managed_run_id = r.id
    FROM agent_runs AS r WHERE r.runner_type = 1 AND r.devbox_instance_id = i.id
    """
  end

  def down do
    execute "DROP TRIGGER bind_devbox_to_agent_run ON agent_runs"
    execute "DROP FUNCTION bind_devbox_to_agent_run()"
    alter table(:devbox_instances), do: remove(:managed_run_id)
  end
end
