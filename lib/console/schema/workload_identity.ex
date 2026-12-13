defmodule Console.Schema.WorkloadIdentity do
  @moduledoc """
  The Kubernetes identity a deployment operator gave a workload, as the operator registered it when it created the
  workload, see `Console.Federation.Registry`.  The workload's projected service account token is held to exactly this, so
  the console never has to guess a namespace, service account or pod name from conventions shared with the operator.

    * `kind` / `ref_id` - which workload, see `Console.Federation.Identity`.  The run's id, or the cluster's for the devbox gateway
    * `pod_name` / `pod_prefix` - exactly one: the pod's name, or the prefix (ending in a dash) of the pods a job or
      deployment names
  """
  use Console.Schema.Base
  alias Console.Schema.Cluster

  schema "workload_identities" do
    field :kind,            :string
    field :ref_id,          Ecto.UUID
    field :namespace,       :string
    field :service_account, :string
    field :pod_name,        :string
    field :pod_prefix,      :string

    belongs_to :cluster, Cluster

    timestamps()
  end

  def for_workload(query \\ __MODULE__, kind, ref_id, cluster_id) do
    from(w in query, where: w.kind == ^kind and w.ref_id == ^ref_id and w.cluster_id == ^cluster_id)
  end

  def runs(query \\ __MODULE__), do: from(w in query, where: w.kind != "devbox-gateway")

  def older_than(query \\ __MODULE__, dt), do: from(w in query, where: w.updated_at < ^dt)

  # dns-1123: a label for namespaces and service accounts, a subdomain for pod names
  @label ~r/^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$/
  @subdomain ~r/^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$/

  @valid ~w(kind ref_id namespace service_account pod_name pod_prefix cluster_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_required(~w(kind ref_id namespace service_account cluster_id)a)
    |> validate_format(:namespace, @label)
    |> validate_format(:service_account, @subdomain)
    |> validate_format(:pod_name, @subdomain)
    |> validate_format(:pod_prefix, ~r/^[a-z0-9]([-a-z0-9.]{0,250}[a-z0-9])?-$/)
    |> validate_one_pod_rule()
    |> foreign_key_constraint(:cluster_id)
    |> unique_constraint([:kind, :ref_id])
  end

  defp validate_one_pod_rule(cs) do
    case {get_field(cs, :pod_name), get_field(cs, :pod_prefix)} do
      {n, nil} when is_binary(n) -> cs
      {nil, p} when is_binary(p) -> cs
      _ -> add_error(cs, :pod_name, "exactly one of pod_name and pod_prefix is required")
    end
  end
end
