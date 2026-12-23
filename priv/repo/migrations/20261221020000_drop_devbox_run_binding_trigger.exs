defmodule Console.Repo.Migrations.DropDevboxRunBindingTrigger do
  use Ecto.Migration

  # An earlier version of RememberManagedDevboxInstances stamped devbox instances with a plpgsql trigger, which
  # postgres-compatible dbs without plpgsql can't run.  Runs stamp their instance themselves now (see
  # `Console.Devboxes.AgentRuns.bind_instance/1`), so drop it wherever it was created and catch up any instance whose
  # run was made in between.
  def up do
    if exists?("SELECT 1 FROM pg_trigger WHERE tgname = $1", ["bind_devbox_to_agent_run"]),
      do: execute("DROP TRIGGER bind_devbox_to_agent_run ON agent_runs")
    if exists?("SELECT 1 FROM pg_proc WHERE proname = $1", ["bind_devbox_to_agent_run"]),
      do: execute("DROP FUNCTION bind_devbox_to_agent_run()")

    execute """
    UPDATE devbox_instances AS i SET managed_run_id = r.id
    FROM agent_runs AS r
    WHERE r.runner_type = 1 AND r.devbox_instance_id = i.id AND i.managed_run_id IS NULL
    """
  end

  def down, do: :ok

  defp exists?(sql, params) do
    flush()
    %{num_rows: n} = repo().query!(sql, params, log: false)
    n > 0
  end
end
