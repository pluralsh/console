defmodule Console.Repo.Migrations.AddDevboxFkAndSweepIndexes do
  use Ecto.Migration

  # From an audit of the devbox tables' queries. Every partial predicate is an IS [NOT] NULL test, which the planner
  # matches whatever plan a query gets.
  def change do
    # deleting a snapshot nulls instances' snapshot_id (on_delete: :nilify_all), which pruning does whenever a
    # snapshot lands at a workbench's limit: without this, a scan of every instance per delete
    create_if_not_exists index(:devbox_instances, [:snapshot_id], where: "snapshot_id IS NOT NULL")

    # deleting an instance or thread nulls the approvals raised on it, once per deleted row: a devbox delete cascading
    # through its instances and threads scanned every approval for each
    create_if_not_exists index(:workbench_mcp_approvals, [:session_id], where: "session_id IS NOT NULL")
    create_if_not_exists index(:workbench_mcp_approvals, [:instance_id], where: "instance_id IS NOT NULL")

    # a workbench's instances are listed newest first and paged, and ended ones are kept: ordered by the index, a
    # page stops early instead of sorting every instance the workbench ever had. Still leads with workbench_id, so it
    # serves the foreign key and the other per-workbench lookups the old index did
    create_if_not_exists index(:devbox_instances, [:workbench_id, :inserted_at])
    drop_if_exists index(:devbox_instances, [:workbench_id])

    # the per-minute approvals sweep: decided approvals pile up forever, so its (status, expires_at) index barely
    # narrows these. Only approvals still awaiting delivery or execution are indexed
    create_if_not_exists index(:workbench_mcp_approvals, [:updated_at],
      name: :workbench_mcp_approvals_undelivered_index,
      where: "delivered_at IS NULL AND session_id IS NOT NULL"
    )
    create_if_not_exists index(:workbench_mcp_approvals, [:decided_at],
      name: :workbench_mcp_approvals_unexecuted_index,
      where: "executed_at IS NULL"
    )
  end
end
