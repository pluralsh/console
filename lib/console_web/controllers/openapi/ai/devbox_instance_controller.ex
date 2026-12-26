defmodule ConsoleWeb.OpenAPI.AI.DevboxInstanceController do
  @moduledoc """
  OpenAPI controller for devbox instances: starting them on a workbench, and suspending, resuming, keeping awake
  and cancelling them.
  """
  use ConsoleWeb, :api_controller
  import Console.Deployments.Policies, only: [allow: 3]
  alias Console.Devboxes
  alias Console.Devboxes.Billing
  alias Console.Deployments.Workbenches
  alias Console.Schema.{DevboxInstance, User}

  plug Scope, [resource: :workbench, action: :read] when action in [:show, :index]
  plug Scope, [resource: :workbench, action: :write] when action in [:create, :suspend, :resume, :cancel, :keep_awake, :cancel_keep_awake]

  @doc """
  Fetches a devbox instance by id.
  """
  operation :show,
    operation_id: "GetDevboxInstance",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.read"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def show(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.fetch_instance(id, user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end

  @doc """
  Lists a workbench's devbox instances, newest first.  Only live ones unless `include_ended` or `status` says otherwise.
  """
  operation :index,
    operation_id: "ListDevboxInstances",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.read"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the workbench"],
      status: [in: :query, schema: %{type: :string, enum: Enum.map(DevboxInstance.Status.__enum_map__(), &to_string(elem(&1, 0)))},
               required: false, description: "Only instances in this status (overrides include_ended)"],
      mine: [in: :query, schema: %{type: :boolean}, required: false, description: "Only instances you started"],
      include_ended: [in: :query, schema: %{type: :boolean}, required: false, description: "Also list completed, failed and cancelled instances"],
      page: [in: :query, schema: %{type: :integer}, required: false, description: "Page number for pagination"],
      per_page: [in: :query, schema: %{type: :integer}, required: false, description: "Number of items per page"]
    ],
    responses: [ok: OpenAPI.AI.DevboxInstance.List]
  def index(conn, %{"id" => workbench_id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    with {:ok, workbench} <- allow(Workbenches.get_workbench!(workbench_id), user, :read) do
      DevboxInstance.for_workbench(workbench.id)
      |> DevboxInstance.visible_to(user)
      |> apply_filters(conn.private.oaskit.query_params, user)
      |> DevboxInstance.ordered()
      |> paginate(conn, OpenAPI.AI.DevboxInstance)
    end
  end

  defp apply_filters(query, params, %User{id: user_id}) do
    query = case params do
      %{status: s} when is_binary(s) -> DevboxInstance.for_statuses(query, [String.to_existing_atom(s)])
      %{include_ended: true} -> query
      _ -> DevboxInstance.live(query)
    end

    case params do
      %{mine: true} -> DevboxInstance.for_user(query, user_id)
      _ -> query
    end
  end

  @doc """
  Starts an instance of a devbox attached to the workbench.
  """
  operation :create,
    operation_id: "CreateDevboxInstance",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the workbench"]
    ],
    request_body: OpenAPI.AI.DevboxInstanceInput,
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def create(conn, %{"id" => workbench_id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    to_attrs(conn.private.oaskit.body_params || %{})
    |> Devboxes.create_instance(workbench_id, user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end

  @doc """
  Suspends an instance, snapshotting it so it can be resumed.
  """
  operation :suspend,
    operation_id: "SuspendDevboxInstance",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def suspend(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.suspend_instance(id, user)
    |> stop_result(user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end

  @doc """
  Resumes a suspended instance.
  """
  operation :resume,
    operation_id: "ResumeDevboxInstance",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def resume(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.resume_instance(id, user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end

  @doc """
  Cancels an instance, ending it for good.
  """
  operation :cancel,
    operation_id: "CancelDevboxInstance",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def cancel(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.cancel_instance(id, user)
    |> stop_result(user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end

  @doc """
  Keeps an instance awake until a time, clamped to its devbox's limits.
  """
  operation :keep_awake,
    operation_id: "KeepDevboxInstanceAwake",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    request_body: OpenAPI.AI.DevboxKeepAwakeInput,
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def keep_awake(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    with {:ok, until} <- parse_until(conn.private.oaskit.body_params) do
      Devboxes.keep_awake(id, until, user)
      |> successful(conn, OpenAPI.AI.DevboxInstance)
    end
  end

  defp parse_until(%{until: %DateTime{} = until}), do: {:ok, until}
  defp parse_until(%{until: until}) when is_binary(until) do
    case DateTime.from_iso8601(until) do
      {:ok, dt, _} -> {:ok, dt}
      _ -> {:error, "until must be an ISO 8601 datetime"}
    end
  end
  defp parse_until(_), do: {:error, "until is required"}

  @doc """
  Ends a keep-awake request on an instance, so it can be suspended when idle.
  """
  operation :cancel_keep_awake,
    operation_id: "CancelDevboxKeepAwake",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def cancel_keep_awake(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.cancel_keep_awake(id, user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end

  # stopping someone else's personal Antigravity instance grants no access to its summary or checkouts, as over graphql
  defp stop_result({:ok, %DevboxInstance{user_id: id}} = result, %User{id: id}) when is_binary(id), do: result
  defp stop_result({:ok, %DevboxInstance{} = inst} = result, _) do
    case Billing.personal_agy?(inst) do
      true -> {:ok, %{id: inst.id, status: inst.status}}
      false -> result
    end
  end
  defp stop_result(result, _), do: result
end
