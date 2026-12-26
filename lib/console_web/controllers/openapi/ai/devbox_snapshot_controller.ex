defmodule ConsoleWeb.OpenAPI.AI.DevboxSnapshotController do
  @moduledoc """
  OpenAPI controller for devbox snapshots: taking them of an instance, and restoring new instances from them.
  """
  use ConsoleWeb, :api_controller
  import Console.Deployments.Policies, only: [allow: 3]
  alias Console.Devboxes
  alias Console.Deployments.Workbenches
  alias Console.Schema.DevboxSnapshot

  plug Scope, [resource: :workbench, action: :read] when action in [:show, :index]
  plug Scope, [resource: :workbench, action: :write] when action in [:create, :delete, :restore]

  @doc """
  Fetches a devbox snapshot by id.
  """
  operation :show,
    operation_id: "GetDevboxSnapshot",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.read"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the snapshot"]
    ],
    responses: [ok: OpenAPI.AI.DevboxSnapshot]
  def show(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.get_snapshot!(id)
    |> allow(user, :read)
    |> successful(conn, OpenAPI.AI.DevboxSnapshot)
  end

  @doc """
  Lists a workbench's devbox snapshots, newest first.
  """
  operation :index,
    operation_id: "ListDevboxSnapshots",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.read"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the workbench"],
      page: [in: :query, schema: %{type: :integer}, required: false, description: "Page number for pagination"],
      per_page: [in: :query, schema: %{type: :integer}, required: false, description: "Number of items per page"]
    ],
    responses: [ok: OpenAPI.AI.DevboxSnapshot.List]
  def index(conn, %{"id" => workbench_id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    with {:ok, workbench} <- allow(Workbenches.get_workbench!(workbench_id), user, :read) do
      DevboxSnapshot.for_workbench(workbench.id)
      |> DevboxSnapshot.ordered()
      |> paginate(conn, OpenAPI.AI.DevboxSnapshot)
    end
  end

  @doc """
  Snapshots a devbox instance.
  """
  operation :create,
    operation_id: "CreateDevboxSnapshot",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    request_body: OpenAPI.AI.DevboxSnapshotInput,
    responses: [ok: OpenAPI.AI.DevboxSnapshot]
  def create(conn, %{"id" => instance_id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    to_attrs(conn.private.oaskit.body_params || %{})
    |> Devboxes.create_snapshot(instance_id, user)
    |> successful(conn, OpenAPI.AI.DevboxSnapshot)
  end

  @doc """
  Deletes a devbox snapshot.
  """
  operation :delete,
    operation_id: "DeleteDevboxSnapshot",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the snapshot"]
    ],
    responses: [ok: OpenAPI.AI.DevboxSnapshot]
  def delete(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Devboxes.delete_snapshot(id, user)
    |> successful(conn, OpenAPI.AI.DevboxSnapshot)
  end

  @doc """
  Starts a new instance restored from a ready snapshot, on the snapshot's workbench.
  """
  operation :restore,
    operation_id: "RestoreDevboxSnapshot",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the snapshot"]
    ],
    request_body: OpenAPI.AI.DevboxInstanceInput,
    responses: [ok: OpenAPI.AI.DevboxInstance]
  def restore(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)
    snapshot = Devboxes.get_snapshot!(id)

    to_attrs(conn.private.oaskit.body_params || %{})
    |> Map.put(:snapshot_id, snapshot.id)
    |> Devboxes.create_instance(snapshot.workbench_id, user)
    |> successful(conn, OpenAPI.AI.DevboxInstance)
  end
end
