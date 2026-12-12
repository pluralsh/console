defmodule Console.Federation.Workload do
  @moduledoc """
  Scoped cluster tokens for workloads running on a federated cluster.

  A workload (a stack run, sentinel run, agent run, the devbox gateway, or the operator itself) proves who it is with a
  projected service account token, see `Console.Federation.Identity`, and is minted one of these in exchange.  The
  token is a short lived jwt of type `workload` which resolves to the workload's cluster as a principal carrying
  scopes, so it can only do what that kind of workload needs, and only to the resource it is bound to (the `ids`).  It
  only verifies while the workload is live, and is never a console login (`Console.Guardian` rejects it).

  The operator's own token is the exception: it is the cluster, unrestricted, just as its deploy token was.
  """
  alias Console.Federation
  alias Console.Federation.Identity
  alias Console.Schema.Cluster
  alias Console.Schema.AccessToken.Scope

  @typ "workload"
  @ttl 15 * 60
  @cache Console.conf(:local_cache)
  @cluster_ttl :timer.seconds(30)

  # what Guardian signs for
  defstruct [:cluster_id, :kind, :run_id]

  @type t :: %__MODULE__{}

  def typ(), do: @typ
  def ttl(), do: @ttl

  @doc """
  Mints a token for a workload.  `scopes` is nil only for the operator, every other kind must be restricted.  `ids`
  are the resource ids the scopes are bound to, an empty list leaves them unbound.
  """
  @spec mint(Cluster.t, binary, binary, [binary] | nil, [binary] | nil) :: {:ok, binary, DateTime.t} | {:error, binary}
  def mint(%Cluster{id: cluster_id}, kind, run_id, scopes, ids) do
    case valid_scopes?(kind, scopes) do
      false -> {:error, "workload tokens must be scoped"}
      true ->
        claims = %{
          "cluster_id" => cluster_id,
          "kind" => kind,
          "wl_run" => run_id,
          "scopes" => scopes || [],
          "ids" => ids || [],
          "unrestricted" => is_nil(scopes)
        }
        resource = %__MODULE__{cluster_id: cluster_id, kind: kind, run_id: run_id}

        with {:ok, token, %{"exp" => exp}} <- Console.Guardian.encode_and_sign(resource, claims, token_type: @typ, ttl: {@ttl, :second}),
          do: {:ok, token, DateTime.from_unix!(exp)}
    end
  end

  defp valid_scopes?("operator", nil), do: true
  defp valid_scopes?(kind, [_ | _] = scopes) when kind != "operator", do: Enum.all?(scopes, &is_binary/1)
  defp valid_scopes?(_, _), do: false

  @doc "Whether a bearer token claims to be a workload token.  Unverified, only for routing a token to `principal/1`."
  @spec workload_token?(term) :: boolean
  def workload_token?(token) when is_binary(token) do
    with [_, payload, _] <- String.split(token, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"typ" => @typ}} <- Jason.decode(json) do
      true
    else
      _ -> false
    end
  end
  def workload_token?(_), do: false

  @doc """
  Whether a cluster principal may act on the resource `id`.  Unscoped clusters always may, a scoped workload only on the
  resources its token is bound to.  For code paths which check cluster ownership by hand instead of through the
  policy layer, which already honors scope ids.
  """
  @spec bound?(Cluster.t, binary) :: boolean
  def bound?(%Cluster{scopes: [_ | _] = scopes}, id), do: Enum.any?(scopes, &id_bound?(&1, id))
  def bound?(_, _), do: true

  defp id_bound?(%Scope{ids: [_ | _] = ids}, id), do: id in ids
  defp id_bound?(_, _), do: true

  @notification_scopes %{
    stack_run: "stack_run.write",
    sentinel_run: "sentinel_run_job.write",
    agent_run: "agent_run.write"
  }

  @doc """
  Whether a deploy agent notification (`%{resource, resource_id}`) is for a cluster principal.  Notifications are published
  to the whole cluster, so scoped workloads only get the ones for the resources they are bound to.
  """
  @spec notification_allowed?(Cluster.t, map) :: boolean
  def notification_allowed?(%Cluster{scopes: [_ | _] = scopes} = cluster, %{resource: resource, resource_id: id}) do
    case Map.fetch(@notification_scopes, resource) do
      {:ok, scope} -> Enum.any?(scopes, &(scope in List.wrap(&1.apis))) and bound?(cluster, id)
      :error -> false
    end
  end
  def notification_allowed?(_, _), do: true

  @doc """
  Verifies a workload token and resolves it to the cluster it is a principal of, with its scopes applied.
  """
  @spec principal(binary) :: {:ok, Cluster.t} | {:error, :invalid_token}
  def principal(token) when is_binary(token) do
    with {:ok, claims} <- Console.Guardian.decode_and_verify(token, %{"typ" => @typ}),
         {:ok, claims} <- shape(claims),
         true <- live?(claims),
         %Cluster{} = cluster <- cluster(claims["cluster_id"]),
         %Cluster{} = principal <- scoped(cluster, claims) do
      {:ok, principal}
    else
      _ -> {:error, :invalid_token}
    end
  end
  def principal(_), do: {:error, :invalid_token}

  defp shape(%{"cluster_id" => cid, "kind" => kind, "wl_run" => run, "scopes" => scopes, "ids" => ids} = claims)
      when is_binary(cid) and is_binary(kind) and is_binary(run) and is_list(scopes) and is_list(ids),
    do: {:ok, claims}
  defp shape(_), do: :error

  # an unrestricted token is only ever the operator's, whatever the claims say
  defp scoped(cluster, %{"kind" => "operator", "unrestricted" => true, "wl_run" => run} = claims),
    do: %{cluster | workload: %{kind: "operator", run_id: run, exp: claims["exp"]}}
  defp scoped(cluster, %{"kind" => kind, "wl_run" => run, "scopes" => [_ | _] = scopes, "ids" => ids} = claims),
    do: %{cluster | scopes: [%Scope{apis: scopes, ids: ids}], workload: %{kind: kind, run_id: run, exp: claims["exp"]}}
  # a token without scopes which isn't the operator's would be unrestricted, so it never resolves at all
  defp scoped(_, _), do: nil

  defp live?(%{"kind" => "operator", "cluster_id" => cid}), do: Federation.federated?(cid)
  defp live?(%{"kind" => kind, "wl_run" => run}), do: Identity.live?(kind, run)

  defp cluster(id) do
    Console.Cache.fetch_or_store(@cache, {:workload_cluster, id}, fn -> Console.Repo.get(Cluster, id) end,
      ttl: @cluster_ttl, negative_ttl: @cluster_ttl)
  end
end
