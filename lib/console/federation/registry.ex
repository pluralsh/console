defmodule Console.Federation.Registry do
  @moduledoc """
  Where a deployment operator registers the Kubernetes identity it gave a workload, namespace, service account and pod
  name, as it creates the workload.  The workload's projected service account token is then held to exactly that (see
  `Console.Federation.Identity`), so the console and the operator share an API rather than naming conventions.

  A run's identity is stored on the run (`pod_identity`) and goes with it.  The devbox gateway belongs to its cluster rather
  than a run, so its identity is kept with the cluster's federation, among the `workloads` the operator reports.

  Only the operator of the cluster a workload belongs to may register it, and only while the workload is live.  Registering
  again replaces the identity, which is how a retry or a recreated pod stays correct.  The operator is already trusted
  with its whole cluster, so beyond that the checks are that the names are well formed.
  """
  alias Console.Repo
  alias Console.Federation.{Identity, Workloads}
  alias Console.Schema.{Cluster, ClusterFederation, PodIdentity}

  @type error :: {:error, binary}

  @spec register(Cluster.t, map) :: {:ok, term} | error
  def register(%Cluster{id: cluster_id}, %{kind: kind, id: id} = attrs) when is_binary(kind) do
    with {:ok, exp} <- Identity.base(kind, id),
         :ok <- owned(exp, cluster_id) do
      store(exp, Map.take(attrs, ~w(namespace service_account pod_name pod_prefix)a))
    end
  end
  def register(_, _), do: {:error, "a workload kind and id are required"}

  # a workload another cluster runs looks like one which doesn't exist
  defp owned(%Identity{cluster_id: cluster_id}, cluster_id), do: :ok
  defp owned(_, _), do: {:error, "workload not found or no longer running"}

  # the gateway is the cluster's
  defp store(%Identity{kind: "devbox-gateway", cluster_id: cluster_id}, attrs) do
    with %ClusterFederation{} = fed <- Console.Federation.get(cluster_id) || {:error, "cluster is not federated"},
         {:ok, workloads} <- Workloads.sanitize(%{"devbox-gateway" => stringify(attrs)}) do
      fed
      |> ClusterFederation.changeset(%{workloads: Map.merge(fed.workloads || %{}, workloads)})
      |> Repo.update()
      |> invalid("invalid gateway identity")
    end
  end
  defp store(%Identity{record: record}, attrs) do
    # every field is sent, so replacing an identity doesn't keep a pod name the new one has no use for
    whole = Map.merge(%{namespace: nil, service_account: nil, pod_name: nil, pod_prefix: nil}, attrs)

    record
    |> Ecto.Changeset.cast(%{pod_identity: whole}, [])
    |> Ecto.Changeset.cast_embed(:pod_identity, required: true, with: &PodIdentity.changeset/2)
    |> Repo.update()
    |> invalid("invalid workload identity")
  end

  defp stringify(attrs), do: Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

  defp invalid({:ok, _} = ok, _), do: ok
  defp invalid({:error, %Ecto.Changeset{} = cs}, msg), do: {:error, "#{msg}: #{inspect(errors(cs))}"}
  defp invalid({:error, _} = err, _), do: err

  defp errors(cs) do
    Ecto.Changeset.traverse_errors(cs, fn {msg, _} -> msg end)
  end
end
