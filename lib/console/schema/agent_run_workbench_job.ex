defmodule Console.Schema.AgentRunWorkbenchJob do
  use Console.Schema.Base
  alias Console.Schema.{AgentRun, WorkbenchJob}

  @primary_key {:agent_run_id, :binary_id, autogenerate: false}
  schema "agent_run_workbench_jobs" do
    belongs_to :agent_run, AgentRun, define_field: false
    belongs_to :workbench_job, WorkbenchJob
  end
end
