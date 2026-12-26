defmodule ConsoleWeb.Controllers.Base do
  alias Phoenix.Controller

  def to_attrs(struct) do
    Console.mapify(struct)
    |> Enum.reject(fn {_, v} -> is_nil(v) end)
    |> Map.new()
  end

  def successful(%{__struct__: _} = struct, conn, schema),
    do: Controller.json(conn, schema.wire_format(struct))
  def successful({:ok, result}, conn, schema),
    do: Controller.json(conn, schema.wire_format(result))
  def successful(pass, _, _), do: pass

  def paginate(query, conn, schema, mapper \\ & &1) do
    Console.Repo.paginate(query, pagination(conn))
    |> Enum.map(mapper)
    |> then(&Controller.json(conn, schema.wire_format(&1)))
  end

  @doc """
  Drops a resource's helm values unless the user passes `action` on it, as graphql does for `helm.values`, see
  `Console.GraphQl.Resolvers.Deployments.helm_values/3`
  """
  def hide_helm_values(%{helm: %Console.Schema.Service.Helm{} = helm} = resource, user, action) do
    case Console.Deployments.Policies.allow(resource, user, action) do
      {:ok, _} -> resource
      _ -> %{resource | helm: Console.Schema.Service.Helm.put_values(helm, nil)}
    end
  end
  def hide_helm_values(resource, _, _), do: resource

  def pagination(conn) do
    case conn.private.oaskit.query_params do
      %{page: p, per_page: pp} -> [limit: pp, offset: (p - 1) * pp]
      _ -> []
    end
  end
end
