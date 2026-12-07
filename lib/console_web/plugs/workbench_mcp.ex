defmodule ConsoleWeb.Plugs.WorkbenchMCP do
  @moduledoc """
  Resolves the workbench addressed by the request path, enforces read access for the
  authenticated user, then hands off to the anubis streamable http transport.

  Two things are handled here rather than in anubis: the devbox thread a devbox caller names with `X-Devbox-Thread`
  (checked against its own instance), which edit tool approvals are raised on, and replies to the elicitations
  console sends for approvals, which anubis would hold until the waiting tool call returned
  (see `Console.AI.Workbench.MCP.Approvals`).

  Mounted behind a static forward prefix, so `path_info` is the remainder of the path, ie
  `["<workbench-id>"]` for `/mcp/workbench/<workbench-id>`.
  """
  @behaviour Plug
  import Plug.Conn
  alias Anubis.Server.Transport.StreamableHTTP
  alias Console.AI.Workbench.MCP.Server
  alias Console.Deployments.{Policies, Workbenches}
  alias Console.Repo
  alias Console.AI.Workbench.MCP.Approvals
  alias Console.Schema.{DevboxInstanceSession, User, Workbench, WorkbenchTool}

  # an elicited edit tool call holds its request open while the user approves it (up to 10 minutes) and then while
  # console runs it, and a pod exec can run for up to 30 minutes on top of that.  devbox calls stop waiting long before
  @request_timeout :timer.minutes(45)

  @doc false
  def request_timeout(), do: @request_timeout

  @impl Plug
  def init(opts) do
    opts
    |> Keyword.put_new(:server, Server)
    |> Keyword.put_new(:request_timeout, @request_timeout)
    |> StreamableHTTP.Plug.init()
  end

  @impl Plug
  def call(%Plug.Conn{path_info: [id]} = conn, opts) do
    conn = fetch_query_params(conn)

    with {:user, %User{} = user} <- {:user, Guardian.Plug.current_resource(conn)},
         {:bench, %Workbench{} = bench} <- {:bench, workbench(id)},
         {:devbox, true} <- {:devbox, devbox_allowed?(conn, bench)},
         {:filter, {:ok, filter}} <- {:filter, filter(conn.query_params)},
         {:allow, {:ok, %Workbench{} = bench}} <- {:allow, Policies.allow(bench, user, :read)},
         {:thread, {:ok, session_id}} <- {:thread, thread(conn)} do
      conn
      |> assign(:mcp, %{
        user: user,
        workbench: Repo.preload(bench, [:agent_runtime]),
        filter: filter,
        instance_id: instance_id(conn),
        session_id: session_id
      })
      |> dispatch(user, opts)
    else
      {:user, _} -> deny(conn, 401, "unauthenticated")
      {:bench, _} -> deny(conn, 404, "workbench not found")
      {:devbox, _} -> deny(conn, 403, "devbox instances can only reach their own workbench")
      {:filter, _} -> deny(conn, 400, "unknown tool category in the categories filter")
      {:allow, _} -> deny(conn, 403, "you do not have read access to this workbench")
      {:thread, _} -> deny(conn, 403, "devbox thread not found on this instance")
    end
  end
  def call(conn, _), do: deny(conn, 404, "workbench not found")

  defp devbox_allowed?(%Plug.Conn{assigns: %{devbox_instance: %{workbench_id: id}}}, %Workbench{id: id}), do: true
  defp devbox_allowed?(%Plug.Conn{assigns: %{devbox_instance: _}}, _), do: false
  defp devbox_allowed?(_, _), do: true

  defp instance_id(%Plug.Conn{assigns: %{devbox_instance: %{id: id}}}), do: id
  defp instance_id(_), do: nil

  # replies to our own elicitations go to their approval; everything else is anubis's
  defp dispatch(%Plug.Conn{method: "POST", body_params: %{"id" => rpc_id} = body} = conn, user, opts)
       when not is_map_key(body, "method") do
    case Approvals.from_elicitation_id(rpc_id) do
      nil -> StreamableHTTP.Plug.call(conn, opts)
      approval_id -> elicitation_reply(conn, approval_id, body, user)
    end
  end
  defp dispatch(conn, _, opts), do: StreamableHTTP.Plug.call(conn, opts)

  # a devbox's replies would come from its agent, so they never count
  defp elicitation_reply(%Plug.Conn{assigns: %{devbox_instance: _}} = conn, _, _, _),
    do: deny(conn, 403, "devbox instances can't answer approvals")
  defp elicitation_reply(conn, approval_id, body, user) do
    session = conn |> get_req_header("mcp-session-id") |> List.first()
    case Approvals.elicitation_reply(approval_id, body, user, session) do
      {:ok, _} -> send_resp(conn, 202, "")
      {:error, msg} -> deny(conn, 409, inspect_error(msg))
    end
  end

  defp inspect_error(msg) when is_binary(msg), do: msg
  defp inspect_error(msg), do: inspect(msg)

  # the thread a devbox caller is working in, which must be one of its own instance's
  # (imported sessions have no console thread, and send the header empty)
  defp thread(%Plug.Conn{assigns: %{devbox_instance: %{id: inst_id}}} = conn) do
    case conn |> get_req_header("x-devbox-thread") |> Enum.map(&String.trim/1) do
      [tid | _] when tid != "" ->
        with {:ok, tid} <- Ecto.UUID.cast(tid),
             %DevboxInstanceSession{instance_id: ^inst_id, id: id} <- Repo.get(DevboxInstanceSession, tid) do
          {:ok, id}
        else
          _ -> :error
        end
      _ -> {:ok, nil}
    end
  end
  defp thread(_), do: {:ok, nil}

  defp workbench(id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
      do: Workbenches.get_workbench(id)
  end

  defp filter(%{"tools" => tools}), do: {:ok, {:names, split(tools)}}
  defp filter(%{"categories" => categories}) do
    with {:ok, categories} <- cast_categories(split(categories)),
      do: {:ok, {:categories, categories}}
  end
  defp filter(_), do: {:ok, :all}

  defp cast_categories(values) do
    Enum.reduce_while(values, {:ok, []}, fn value, {:ok, acc} ->
      case Ecto.Type.cast(WorkbenchTool.Category, value) do
        {:ok, category} -> {:cont, {:ok, [category | acc]}}
        _ -> {:halt, :error}
      end
    end)
  end

  defp split(value), do: String.split(value, ",", trim: true)

  defp deny(conn, status, message) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: message}))
    |> halt()
  end
end
