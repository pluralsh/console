defmodule Console.GraphQl.RunApi do
  @moduledoc """
  The slice of the main GraphQL api that run workloads call with the user token they're given (`plural_creds`), served on
  the external host at `/ext/run/gql` too.

  It exists for split horizon consoles, whose main host (and `/gql`) is private while the external host serving `/ext`
  is public: stack and agent runs on remote clusters can only reach the external host, so without it every call they make
  as their user fails.  Requests are authenticated exactly as on `/gql`, with a user token, and the user's own permissions
  apply, but only operations whose root fields are listed here run; everything else is refused before resolution.

  The lists are the operations of the agent run mcp server and harness (`go/deployment-operator`) and the terraform
  provider a stack run's terraform uses (`terraform-provider-plural`, through `PLURAL_CONSOLE_URL`).  A workload which
  starts calling something new needs it added here.
  """
  alias Absinthe.Blueprint
  alias Absinthe.Blueprint.Document.{Field, Fragment}

  # the agent run mcp server's tools and the harness, as the run's user
  @agent_queries ~w(agentRun me serviceDeployment serviceTarball)
  @agent_mutations ~w(agentPullRequest agentPrReview updateAgentRunAnalysis updateAgentRunTodos)

  # terraform-provider-plural's resources and data sources
  @terraform_queries ~w(
    agentRuntime bindingPolicy cloudConnection cluster customStackRun deploymentSettings gitRepository group
    infrastructureStack monitor observabilityWebhook policy prAutomation project scmWebhook serviceContext
    serviceDeployment user workbench workbenchDashboard workbenchTool
  )
  @terraform_mutations ~w(
    createBindingPolicy createCluster createCustomStackRun createDashboard createGitRepository createGlobalService
    createGroup createGroupMember createMonitor createOidcProvider createPolicy createProject createPullRequest
    createScmWebhookPointer createServiceAccount createServiceDeployment createStack createWorkbench createWorkbenchCron
    createWorkbenchTool createWorkbenchWebhook deleteBindingPolicy deleteCloudConnection deleteCluster
    deleteCustomStackRun deleteDashboard deleteGitRepository deleteGlobalService deleteGroup deleteGroupMember
    deleteMonitor deleteObservabilityWebhook deleteOidcProvider deletePolicy deleteScmWebhook deleteServiceContext
    deleteServiceDeployment deleteStack deleteWorkbench deleteWorkbenchCron deleteWorkbenchTool deleteWorkbenchWebhook
    detachCluster detachStack saveServiceContext shareSecret triggerRun updateBindingPolicy updateCluster
    updateCustomStackRun updateDashboard updateGitRepository updateGlobalService updateGroup updateMonitor
    updateOidcProvider updatePolicy updateProject updateRbac updateServiceAccount updateServiceDeployment updateStack
    updateUser updateWorkbench updateWorkbenchCron updateWorkbenchTool updateWorkbenchWebhook upsertCloudConnection
    upsertObservabilityWebhook upsertUser
    getWorkbenchWebhook workbenchCron
  )

  @allowed %{
    query: MapSet.new(@agent_queries ++ @terraform_queries ++ ["__typename"]),
    mutation: MapSet.new(@agent_mutations ++ @terraform_mutations ++ ["__typename"])
  }

  @doc "The root fields allowed for each operation type"
  def allowed(), do: @allowed

  @doc """
  The url run workloads should call as their user: the main api when the console has a single host, `/ext/run/gql` on the
  external host when the main one is kept separate (and possibly private).
  """
  @spec url() :: binary
  def url() do
    case split_horizon?() do
      true -> Console.Deployments.Services.api_url("run/gql")
      false -> Console.graphql_endpoint()
    end
  end

  defp split_horizon?(), do: host(Console.conf(:ext_url)) != host(Console.conf(:url))

  defp host(url) when is_binary(url), do: URI.parse(url).host
  defp host(_), do: nil

  @doc "The Absinthe.Plug pipeline for `/ext/run/gql`: the default one, refusing root fields outside the allowlist"
  def pipeline(config, opts) do
    config
    |> Absinthe.Plug.default_pipeline(opts)
    # after the schema is applied, so even a refused operation carries what telemetry handlers expect of it
    |> Absinthe.Pipeline.insert_after(Absinthe.Phase.Schema, __MODULE__.Phase)
  end

  @doc "The root fields of the current operation which aren't allowed, empty if it may run"
  @spec disallowed(Blueprint.t()) :: [binary]
  def disallowed(%Blueprint{} = bp) do
    case Blueprint.current_operation(bp) do
      %{type: type, selections: selections} ->
        allowed = Map.get(@allowed, type, MapSet.new())

        root_fields(selections, bp, MapSet.new())
        |> Enum.reject(&MapSet.member?(allowed, &1))
        |> Enum.uniq()

      _ ->
        []
    end
  end

  defp root_fields(selections, bp, seen) do
    Enum.flat_map(selections, fn
      %Field{name: name} ->
        [name]

      %Fragment.Inline{selections: sels} ->
        root_fields(sels, bp, seen)

      %Fragment.Spread{name: name} ->
        case {MapSet.member?(seen, name), Enum.find(bp.fragments, &(&1.name == name))} do
          {false, %Fragment.Named{selections: sels}} ->
            root_fields(sels, bp, MapSet.put(seen, name))

          _ ->
            []
        end

      _ ->
        []
    end)
  end

  defmodule Phase do
    @moduledoc false
    use Absinthe.Phase
    alias Console.GraphQl.RunApi

    def run(bp, _opts) do
      case RunApi.disallowed(bp) do
        [] ->
          {:ok, bp}

        fields ->
          error = %Absinthe.Phase.Error{
            phase: __MODULE__,
            message:
              "#{Enum.join(fields, ", ")} is not available on the run api, only on the console's main api"
          }

          {:jump, put_in(bp.execution.validation_errors, [error]), Absinthe.Phase.Document.Result}
      end
    end
  end
end
