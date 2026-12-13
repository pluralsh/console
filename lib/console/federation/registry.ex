defmodule Console.Federation.Registry do
  @moduledoc """
  Where a deployment operator registers the Kubernetes identity it gave a workload, namespace, service account and pod
  name, as it creates the workload.  The workload's projected service account token is then held to exactly that (see
  `Console.Federation.Identity`), so the console and the operator share an API rather than naming conventions.

  Only the operator of the cluster a workload belongs to may register it, and only while the workload is live.  Registering
  again replaces the identity, which is how a retry or a recreated pod stays correct.  The operator is already trusted
  with its whole cluster, so beyond that the checks are that the names are well formed.
  """
  alias Console.Repo
  alias Console.Federation.Identity
  alias Console.Schema.{Cluster, WorkloadIdentity}

  # per run registrations are useless once the run is over, the gateway's lives as long as its cluster
  @retention 7 * 24 * 60 * 60

  @type error :: {:error, binary}

  @spec register(Cluster.t, map) :: {:ok, WorkloadIdentity.t} | error
  def register(%Cluster{id: cluster_id}, %{kind: kind, id: id} = attrs) when is_binary(kind) do
    with {:ok, exp} <- Identity.base(kind, id),
         :ok <- owned(exp, cluster_id) do
      %WorkloadIdentity{}
      |> WorkloadIdentity.changeset(Map.merge(attrs, %{kind: kind, ref_id: exp.id, cluster_id: cluster_id}))
      |> Repo.insert(
        on_conflict: {:replace, ~w(namespace service_account pod_name pod_prefix updated_at)a},
        conflict_target: [:kind, :ref_id],
        returning: true
      )
      |> case do
        {:ok, _} = ok -> ok
        {:error, %Ecto.Changeset{} = cs} -> {:error, "invalid workload identity: #{inspect(cs.errors)}"}
        {:error, _} = err -> err
      end
    else
      {:error, _} = err -> err
    end
  end
  def register(_, _), do: {:error, "a workload kind and id are required"}

  # a workload another cluster runs looks like one which doesn't exist
  defp owned(%Identity{cluster_id: cluster_id}, cluster_id), do: :ok
  defp owned(_, _), do: {:error, "workload not found or no longer running"}

  @doc "Drops the registrations of runs which ended long ago"
  @spec prune() :: {non_neg_integer, nil}
  def prune() do
    cutoff = DateTime.add(DateTime.utc_now(), -@retention, :second)

    WorkloadIdentity.runs()
    |> WorkloadIdentity.older_than(cutoff)
    |> Repo.delete_all(timeout: 300_000)
  end
end
