defmodule Console.Repo.Migrations.AddWorkbenchMcpApprovals do
  use Ecto.Migration

  def change do
    create table(:workbench_mcp_approvals, primary_key: false) do
      add :id,             :uuid, primary_key: true
      add :workbench_id,   references(:workbenches, type: :uuid, on_delete: :delete_all)
      add :user_id,        references(:watchman_users, type: :uuid, on_delete: :delete_all)
      add :instance_id,    references(:devbox_instances, type: :uuid, on_delete: :nilify_all)
      add :session_id,     references(:devbox_instance_sessions, type: :uuid, on_delete: :nilify_all)
      add :approver_id,    references(:watchman_users, type: :uuid, on_delete: :nilify_all)
      add :workbench_tool_id, references(:workbench_tools, type: :uuid, on_delete: :nilify_all)
      add :mcp_session_id, :string
      add :tool,           :string
      add :arguments,      :map
      add :explanation,    :text
      add :status,         :integer, default: 0
      add :delivery,       :integer, default: 0
      add :result,         :text
      add :error,          :text
      add :decided_at,     :utc_datetime_usec
      add :expires_at,     :utc_datetime_usec
      add :executed_at,    :utc_datetime_usec
      add :delivered_at,   :utc_datetime_usec
      add :delivery_attempts, :integer, default: 0, null: false
      add :delivery_error, :text

      timestamps()
    end

    create index(:workbench_mcp_approvals, [:workbench_id])
    create index(:workbench_mcp_approvals, [:user_id])
    create index(:workbench_mcp_approvals, [:status, :expires_at])

    alter table(:devbox_instance_interactions) do
      add :mcp_approval_id, references(:workbench_mcp_approvals, type: :uuid, on_delete: :nilify_all)
    end

    create index(:devbox_instance_interactions, [:mcp_approval_id])

    # set while a console-owned mcp approval waits on the thread, so it reads as needing review
    alter table(:devbox_instance_sessions) do
      add :mcp_approval_pending, :boolean, default: false, null: false
    end
  end
end
