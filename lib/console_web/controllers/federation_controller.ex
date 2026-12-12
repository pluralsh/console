defmodule ConsoleWeb.FederationController do
  @moduledoc """
  The endpoints of cluster federation, see `Console.Federation`.

    * `POST /ext/v1/federation/bootstrap` - registers or recovers a cluster's federation, authenticated by its deploy token
    * `POST /ext/v1/federation/exchange` - the operator's exchange of its service account token, which also renews the lease
      and carries signed key publishes
    * `POST /ext/v1/exchange/:kind` - the exchange of a workload's service account token, one endpoint per kind
  """
  use ConsoleWeb, :controller
  alias Console.Federation
  alias Console.Schema.Cluster
  alias ConsoleWeb.Plugs.Token

  def bootstrap(conn, params) do
    with :deploy <- Token.cluster_auth(conn),
         %Cluster{} = cluster <- Token.get_cluster(conn),
         {:ok, res} <- Federation.bootstrap(cluster, params) do
      respond(conn, res)
    else
      nil -> forbidden(conn)
      :workload -> forbidden(conn)
      err -> error(conn, err)
    end
  end

  def exchange(conn, %{"cluster_id" => cluster_id} = params) do
    with {:ok, token} <- bearer(conn),
         {:ok, res} <- Federation.exchange(cluster_id, token, params) do
      respond(conn, res)
    else
      err -> error(conn, err)
    end
  end
  def exchange(conn, _), do: error(conn, {:error, "cluster_id is required"})

  def exchange_workload(conn, %{"kind" => kind} = params) do
    with {:ok, token} <- bearer(conn),
         {:ok, id} <- workload_id(params),
         {:ok, res} <- Federation.exchange_workload(kind, id, token) do
      respond(conn, res)
    else
      err -> error(conn, err)
    end
  end

  defp workload_id(%{"id" => id}) when is_binary(id), do: {:ok, id}
  defp workload_id(%{"cluster_id" => id}) when is_binary(id), do: {:ok, id}
  defp workload_id(_), do: {:error, "id is required"}

  defp bearer(conn) do
    case Plug.Conn.get_req_header(conn, "authorization") do
      ["Bearer " <> token | _] -> {:ok, String.trim(token)}
      _ -> {:error, :unauthorized, "a bearer service account token is required"}
    end
  end

  defp respond(conn, %{status: "pending_approval"} = res), do: conn |> put_status(202) |> json(res)
  defp respond(conn, res), do: json(conn, res)

  defp forbidden(conn), do: conn |> put_status(403) |> json(%{error: "forbidden", code: "forbidden"})

  defp error(conn, {:error, code, msg}), do: conn |> put_status(status(code)) |> json(%{error: msg, code: code})
  defp error(conn, {:error, msg}) when is_binary(msg), do: conn |> put_status(400) |> json(%{error: msg, code: :invalid})
  defp error(conn, _), do: conn |> put_status(400) |> json(%{error: "invalid request", code: :invalid})

  defp status(:unauthorized), do: 401
  defp status(:lease_invalid), do: 401
  defp status(:forbidden), do: 403
  defp status(:not_federated), do: 404
  defp status(code) when code in [:lease_live, :generation_conflict, :key_superseded], do: 409
  defp status(_), do: 400
end
