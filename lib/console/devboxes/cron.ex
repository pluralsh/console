defmodule Console.Devboxes.Cron do
  @moduledoc """
  Scheduled devbox maintenance, wired in `Console.Cron.Scheduler`.
  """
  require Logger
  alias Console.{Devboxes, WorkloadIdentity}
  alias Console.Devboxes.{AgentCredentials, Threads, Updates}

  @doc "Completes instances suspended longer than their box's `completeAfter`"
  def complete_stale_instances() do
    completed = Devboxes.complete_stale_instances()
    Logger.info("completed #{length(completed)} stale devbox instances")
    failed = Devboxes.fail_unstarted_instances()
    Logger.info("failed #{length(failed)} devbox instances that never reached their cluster")
  end

  @doc "Resends late answers whose prompt was cut off before the box took it"
  def deliver_late_answers(), do: Threads.deliver_late_answers()

  @doc "Advances devbox update campaigns: deadlines, then updates of outdated instances within each campaign's concurrency"
  def advance_update_campaigns(), do: Updates.run()

  @doc "Runs a scheduled key rotation step for every enabled workload identity issuer"
  def rotate_workload_identity_keys(), do: WorkloadIdentity.rotate_all()

  @doc "Warns owners of agent subscription credentials expiring within 30 and 7 days"
  def warn_expiring_credentials(), do: AgentCredentials.warn_expiring()

  @doc "Expires, fails and redelivers workbench MCP approvals, see `Console.AI.Workbench.MCP.Approvals.sweep/0`."
  def sweep_mcp_approvals(), do: Console.AI.Workbench.MCP.Approvals.sweep()
end
