defmodule Console.AI.Workbench.MCP.Approvals.Executor do
  @moduledoc """
  Runs an approved workbench MCP edit tool call in console, apart from the MCP request that asked for it, and
  records its outcome on the approval.

  The tool is rebuilt from the approval rather than carried over from the request: the requesting user still has to
  be able to write the workbench, the workbench still has to expose the tool, and its stored arguments are validated
  and run past the workbench's policies again, since the approval can be decided days after it was asked for.
  """
  require Logger
  alias Console.AI.Tool
  alias Console.AI.Workbench.Environment
  alias Console.AI.Workbench.MCP.{Approvals, Edits, Toolset}
  alias Console.Repo
  alias Console.Schema.{User, Workbench, WorkbenchMcpApproval}

  @doc "Starts running an approved call under console's task supervisor."
  @spec start(WorkbenchMcpApproval.t) :: {:ok, pid} | {:error, term}
  def start(%WorkbenchMcpApproval{status: :approved} = approval) do
    Task.Supervisor.start_child(Console.AI.TaskSupervisor, fn -> run(approval) end)
  end

  @doc false
  @spec run(WorkbenchMcpApproval.t) :: {:ok, WorkbenchMcpApproval.t} | {:error, term}
  def run(%WorkbenchMcpApproval{} = approval) do
    outcome =
      try do
        perform(approval)
      rescue
        e ->
          Logger.error("mcp approval #{approval.id} crashed: #{Exception.format(:error, e, __STACKTRACE__)}")
          {:error, "the call failed unexpectedly: #{Exception.message(e)}"}
      end

    Approvals.record_outcome(approval, outcome)
  end

  defp perform(%WorkbenchMcpApproval{} = approval) do
    %{workbench: %Workbench{} = bench, user: %User{} = user} = approval = Repo.preload(approval, [:workbench, :user])
    Tool.context(user: Console.Services.Rbac.preload(user))

    with {:ok, tool} <- find(bench, user, approval.tool),
         {:ok, tool} <- deny_only(Tool.policy(tool, approval.arguments || %{}, Environment.policies(bench))),
         {:ok, validated} <- validate(tool, approval.arguments || %{}) do
      Edits.perform(validated, user, on_output: &Approvals.stream(approval, &1, &2))
    end
  end

  defp find(bench, user, name) do
    Edits.tools(bench, user)
    |> Enum.find(&(Toolset.mcp_name(&1) == name))
    |> case do
      nil -> {:error, "#{name} is no longer available to #{user.email} on this workbench, so it was not run"}
      tool -> {:ok, tool}
    end
  end

  # a policy's approval is moot here, a human already approved; only its denials apply
  defp deny_only({:ok, tool}), do: {:ok, tool}
  defp deny_only({:error, msg}), do: {:error, "#{msg}, so it was not run"}

  defp validate(tool, args) do
    case Tool.validate(tool, args) do
      {:ok, validated} -> {:ok, validated}
      {:error, %Ecto.Changeset{} = cs} -> {:error, "its arguments are no longer valid: #{inspect(cs.errors)}"}
      {:error, err} -> {:error, inspect(err)}
    end
  end
end
