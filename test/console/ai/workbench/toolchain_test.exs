defmodule Console.AI.Workbench.ToolchainTest do
  use Console.DataCase, async: false
  use Mimic

  alias Console.AI.Workbench.{Toolchain, MCP}
  alias Console.Schema.WorkbenchJob

  describe "validate/5" do
    test "native plrl tools resolve for a saved job whose workbench is not loaded" do
      workbench = insert(:workbench, configuration: %{observability: %{metrics: true}})
      job = insert(:workbench_job, workbench: workbench)

      # graphql fetches the job without its workbench, which gates the native plrl tools
      job = Repo.get!(WorkbenchJob, job.id)
      refute Ecto.assoc_loaded?(job.workbench)

      assert {:ok, _} = Toolchain.validate(job, :metrics, "plrl_metrics", %{"query" => "up"}, admin_user())
    end

    test "never starts or lists attached MCP servers for a saved job" do
      workbench = insert(:workbench)
      server = insert(:mcp_server, name: "example", url: "http://localhost:3001/mcp")
      mcp = insert(:workbench_tool, project: workbench.project, name: "example", tool: :mcp, categories: [:integration], mcp_server: server)
      insert(:workbench_tool_association, workbench: workbench, tool: mcp)
      job = insert(:workbench_job, workbench: workbench)

      reject(&MCP.expand_tools/2)
      reject(&MCP.list_tools/1)

      assert {:error, _} = Toolchain.validate(job, :metrics, "plrl_metrics", %{"query" => "up"}, admin_user())
    end
  end
end
