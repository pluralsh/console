defmodule ConsoleWeb.OpenAPI.AI.DevboxThreadController do
  @moduledoc """
  OpenAPI controller for devbox threads, the agent sessions running in a devbox instance.
  """
  use ConsoleWeb, :api_controller
  alias Console.Devboxes
  alias Console.Devboxes.{AgentRuns, Billing, Threads}
  alias Console.Schema.DevboxInstanceSession

  plug Scope, [resource: :workbench, action: :read] when action in [:show, :index]
  plug Scope, [resource: :workbench, action: :write] when action in [:create, :prompt]

  @doc """
  Fetches a devbox thread by id.
  """
  operation :show,
    operation_id: "GetDevboxThread",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.read"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the thread"]
    ],
    responses: [ok: OpenAPI.AI.DevboxThread]
  def show(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    Threads.fetch_thread(id, user)
    |> present()
    |> successful(conn, OpenAPI.AI.DevboxThread)
  end

  @doc """
  Lists an instance's threads and their subagents, newest first.
  """
  operation :index,
    operation_id: "ListDevboxThreads",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.read"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"],
      include_deleted: [in: :query, schema: %{type: :boolean}, required: false, description: "Also list deleted threads"]
    ],
    responses: [ok: OpenAPI.AI.DevboxThread.List]
  def index(conn, %{"id" => instance_id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    with {:ok, instance} <- Devboxes.fetch_instance(instance_id, user),
         :ok <- Billing.check_personal_access(instance, user) do
      DevboxInstanceSession.for_instance(instance.id)
      |> maybe_visible(conn.private.oaskit.query_params)
      |> DevboxInstanceSession.ordered(desc: :inserted_at)
      |> Console.Repo.all()
      |> Enum.map(&present/1)
      |> then(&{:ok, &1})
      |> successful(conn, OpenAPI.AI.DevboxThread)
    end
  end

  defp maybe_visible(query, %{include_deleted: true}), do: query
  defp maybe_visible(query, _), do: DevboxInstanceSession.visible(query)

  @doc """
  Starts a thread in a devbox instance, optionally with a first prompt.
  """
  operation :create,
    operation_id: "CreateDevboxThread",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the instance"]
    ],
    request_body: OpenAPI.AI.DevboxThreadInput,
    responses: [ok: OpenAPI.AI.DevboxThread]
  def create(conn, %{"id" => instance_id}) do
    user = Console.Guardian.Plug.current_resource(conn)

    to_attrs(conn.private.oaskit.body_params || %{})
    |> drop_blank_prompt()
    |> Threads.create_thread(instance_id, user)
    |> present()
    |> successful(conn, OpenAPI.AI.DevboxThread)
  end

  defp drop_blank_prompt(%{prompt: prompt} = attrs) when is_binary(prompt) do
    case String.trim(prompt) do
      "" -> Map.delete(attrs, :prompt)
      _ -> attrs
    end
  end
  defp drop_blank_prompt(attrs), do: attrs

  @doc """
  Prompts a devbox thread.  The prompt is queued if the thread's agent is busy.
  """
  operation :prompt,
    operation_id: "PromptDevboxThread",
    tags: ["devbox"],
    "x-required-scopes": ["workbench.write"],
    parameters: [
      id: [in: :path, schema: %{type: :string}, required: true, description: "The unique identifier of the thread"]
    ],
    request_body: OpenAPI.AI.DevboxPromptInput,
    responses: [ok: OpenAPI.AI.DevboxThread]
  def prompt(conn, %{"id" => id}) do
    user = Console.Guardian.Plug.current_resource(conn)
    body = conn.private.oaskit.body_params

    AgentRuns.user_prompt(id, body.prompt, user, nil, prompt_opts(body))
    |> present()
    |> successful(conn, OpenAPI.AI.DevboxThread)
  end

  defp prompt_opts(%{prompt_id: id}) when is_binary(id) and id != "", do: [prompt_id: id]
  defp prompt_opts(_), do: []

  # the fields graphql derives from the stored ones: the displayed title, the lifecycle stage and the acp session id
  defp present({:ok, thread}), do: {:ok, present(thread)}
  defp present(%DevboxInstanceSession{} = thread) do
    Map.merge(Map.from_struct(thread), %{
      title: DevboxInstanceSession.display_title(thread),
      stage: DevboxInstanceSession.stage(thread),
      session_id: thread.acp_session_id
    })
  end
  defp present(pass), do: pass
end
