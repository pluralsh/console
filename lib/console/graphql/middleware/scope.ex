defmodule Console.Middleware.Scope do
  @behaviour Absinthe.Middleware
  alias Console.Schema.{User, Cluster}

  def call(%{context: %{current_user: %User{scopes: [_ | _]}}} = res, opts) do
    api      = Keyword.get(opts, :api)
    resource = Keyword.get(opts, :resource)
    action   = Keyword.get(opts, :action)

    scopes = generate_scopes(resource, action)
    put_in(res.context.current_user.api, add_scopes(scopes, api))
  end
  # a scoped workload, see `Console.Federation.Workload`.  Unlike users, whose resolvers always consult the policy layer,
  # workloads are checked here as well: plenty of resolvers act for "the authenticated cluster" without asking it anything
  def call(%{context: %{cluster: %Cluster{scopes: [_ | _] = scopes}}} = res, opts) do
    apis = apis(opts)
    case Console.Users.AccessTokens.scopes_match?(scopes, apis, nil) do
      true -> put_in(res.context.cluster.api, apis)
      false -> Absinthe.Resolution.put_result(res, {:error, "token scopes not satisfied"})
    end
  end
  def call(res, _), do: res

  @doc """
  Applies the same scopes to a resolution context, for checks made outside field resolution like a
  subscription's `config`
  """
  def scope_context(%{cluster: %Cluster{scopes: [_ | _]} = cluster} = ctx, opts),
    do: %{ctx | cluster: %{cluster | api: apis(opts)}}
  def scope_context(ctx, opts), do: call(%{context: ctx}, opts).context

  defp apis(opts) do
    api      = Keyword.get(opts, :api)
    resource = Keyword.get(opts, :resource)
    action   = Keyword.get(opts, :action)

    add_scopes(generate_scopes(resource, action), api)
  end

  defp generate_scopes(resource, :write), do: ~w(#{resource}.write)
  defp generate_scopes(resource, :read), do: ~w(#{resource}.read #{resource}.write)
  defp generate_scopes(resource, scope) when not is_nil(scope), do: ~w(#{resource}.#{scope})
  defp generate_scopes(_, _), do: []

  defp add_scopes(scopes, api) when is_binary(api), do: [api | scopes]
  defp add_scopes(scopes, apis) when is_list(apis), do: apis ++ scopes
  defp add_scopes(scopes, _), do: scopes
end
