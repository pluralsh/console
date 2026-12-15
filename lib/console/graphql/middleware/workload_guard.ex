defmodule Console.Middleware.WorkloadGuard do
  @moduledoc """
  Fails closed for scoped workloads (see `Console.Federation.Workload`).  Many resolvers act for the authenticated cluster
  without ever asking the policy layer, so scopes alone can't be relied on to stop a workload reaching them.  Every
  top level field is given this middleware by `Console.ExternalGraphQl`, with `scoped: true` only when the field declares
  `Console.Middleware.Scope`, ie when someone has decided what scopes reach it.
  """
  @behaviour Absinthe.Middleware
  alias Console.Schema.Cluster

  def call(%{context: %{cluster: %Cluster{scopes: [_ | _]}}} = res, opts) do
    case Keyword.get(opts, :scoped, false) do
      true -> res
      false -> Absinthe.Resolution.put_result(res, {:error, "token scopes not satisfied"})
    end
  end
  def call(res, _), do: res

  @doc "Whether a field's middleware list declares scopes"
  @spec scoped?(list) :: boolean
  def scoped?(middleware) do
    Enum.any?(middleware, fn
      {{Console.Middleware.Scope, _}, _} -> true
      {Console.Middleware.Scope, _} -> true
      _ -> false
    end)
  end
end
