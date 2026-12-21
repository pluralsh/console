defmodule Console.Repo.Migrations.AddAgentRunWorkbenchJobsView do
  use Ecto.Migration

  def up do
    execute """
    CREATE VIEW agent_run_workbench_jobs AS
    SELECT DISTINCT ON (link.agent_run_id)
      link.agent_run_id,
      activity.workbench_job_id
    FROM workbench_job_activity_agent_runs AS link
    INNER JOIN workbench_job_activities AS activity
      ON activity.id = link.workbench_job_activity_id
    ORDER BY link.agent_run_id, link.inserted_at DESC, link.id DESC
    """
  end

  def down do
    execute "DROP VIEW IF EXISTS agent_run_workbench_jobs"
  end
end
