defmodule ConsoleWeb.Plugs.WorkloadGuard do
  @moduledoc """
  Fails closed for scoped workloads (see `Console.Federation.Workload`): they can only reach the controller actions in
  `@allowed`, and those still check their scopes through `ConsoleWeb.Plugs.Scope`.  Every controller carries this plug.
  GraphQL is a forward rather than a controller, and is guarded field by field by `Console.Middleware.WorkloadGuard`.
  """
  import Plug.Conn
  alias Console.Schema.Cluster
  alias ConsoleWeb.Plugs.Token

  @allowed %{
    ConsoleWeb.GitController => [:stack_tarball, :sentinel_tarball],
    ConsoleWeb.FederationController => [:bootstrap],
    ConsoleWeb.StackController => [:get_tf_state, :update_tf_state, :lock_tf_state, :unlock_tf_state]
  }

  def init(opts), do: opts

  def call(conn, _) do
    case Token.get_cluster(conn) do
      %Cluster{scopes: [_ | _]} -> check(conn, conn.private[:phoenix_controller], conn.private[:phoenix_action])
      _ -> conn
    end
  end

  defp check(conn, controller, action) do
    case action in Map.get(@allowed, controller, []) do
      true -> conn
      false ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(403, Jason.encode!(%{error: "token scopes not satisfied"}))
        |> halt()
    end
  end
end
