defmodule ConsoleWeb.Plugs.WorkloadDocuments do
  @moduledoc """
  Only lets a scoped workload run the persisted documents its scopes cover on the external GraphQL api, see
  `Console.Federation.Documents`.  Everyone else is untouched.
  """
  import Plug.Conn
  alias Console.Federation.Documents
  alias Console.Schema.Cluster
  alias ConsoleWeb.Plugs.Token

  def init(opts), do: opts

  def call(conn, _) do
    case Token.get_cluster(conn) do
      %Cluster{scopes: [_ | _] = scopes} -> check(conn, Enum.flat_map(scopes, &List.wrap(&1.apis)))
      _ -> conn
    end
  end

  defp check(%Plug.Conn{params: params} = conn, apis) do
    case Documents.allowed_http?(apis, document_id(params), query(params)) do
      true -> conn
      false ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(403, Jason.encode!(%{errors: [%{message: "token scopes not satisfied"}]}))
        |> halt()
    end
  end

  defp document_id(%{"documentId" => id}) when is_binary(id), do: id
  defp document_id(%{"extensions" => %{"persistedQuery" => %{"sha256Hash" => id}}}) when is_binary(id), do: id
  defp document_id(_), do: nil

  defp query(%{"query" => query}) when is_binary(query), do: query
  defp query(_), do: nil
end
