defmodule Console.Repo.Migrations.AddWorkbenchMcpApprovalDelivery do
  use Ecto.Migration

  # These were first added by editing 20261206010000 after it had shipped, so a database that ran an earlier version
  # of it lacks some or all of them. Every step is idempotent to cover whichever version it ran; the foreign key is
  # added on its own since add_if_not_exists with references still adds the constraint unconditionally.
  def up do
    alter table(:workbench_mcp_approvals) do
      add_if_not_exists :workbench_tool_id, :uuid
      add_if_not_exists :delivery_attempts, :integer, default: 0, null: false
      add_if_not_exists :delivery_error, :text
    end

    # checked from here rather than in a plpgsql DO block, which postgres-compatible dbs without plpgsql can't run
    unless exists?("SELECT 1 FROM pg_constraint WHERE conname = $1", ["workbench_mcp_approvals_workbench_tool_id_fkey"]) do
      execute """
      ALTER TABLE workbench_mcp_approvals
        ADD CONSTRAINT workbench_mcp_approvals_workbench_tool_id_fkey
        FOREIGN KEY (workbench_tool_id) REFERENCES workbench_tools(id) ON DELETE SET NULL
      """
    end

    alter table(:devbox_instance_sessions) do
      add_if_not_exists :mcp_approval_pending, :boolean, default: false, null: false
    end
  end

  def down do
    alter table(:devbox_instance_sessions) do
      remove_if_exists :mcp_approval_pending, :boolean
    end

    alter table(:workbench_mcp_approvals) do
      remove_if_exists :delivery_error, :text
      remove_if_exists :delivery_attempts, :integer
      remove_if_exists :workbench_tool_id, :uuid
    end
  end

  defp exists?(sql, params) do
    flush()
    %{num_rows: n} = repo().query!(sql, params, log: false)
    n > 0
  end
end
