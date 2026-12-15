defmodule Console.Schema.ClusterFederation do
  @moduledoc """
  The federated identity of a cluster's deployment operator.

  The operator publishes the public half of its cluster's service account signing keys (`trusted_keys`), and every
  workload on that cluster then authenticates by presenting a projected service account token, which is verified
  against those keys.  See `Console.Federation` for the protocol.

    * `trusted_keys` - `[%{"kid", "jwk", "state" => "current" | "retiring", "retire_at"}]`, public keys only
    * `operator_keys` - `%{"current" => jwk, "previous" => jwk | nil, "previous_until" => iso8601 | nil}`, the
      operator's own ES256 public keys, which sign every publish
    * `lease_id` / `lease_expires_at` - while the lease is live, the deploy token can't replace the keys
    * `pending` - a recovery publish awaiting admin approval, when `recovery` is `:approve`
    * `workloads` - the identities the operator gives each kind of workload, see `Console.Federation.Workloads`
  """
  use Console.Schema.Base
  alias Console.Schema.Cluster

  defenum Recovery, auto: 0, approve: 1

  schema "cluster_federations" do
    field :operator_namespace, :string
    field :operator_sub,       :string
    field :issuer,             :string
    field :generation,         :integer, default: 1
    field :digest,             :string
    field :trusted_keys,       {:array, :map}, default: []
    field :operator_keys,      :map
    field :lease_id,           :string
    field :lease_expires_at,   :utc_datetime_usec
    field :recovery,           Recovery, default: :auto
    field :pending,            :map
    field :workloads,          :map, default: %{}
    # when the operator first exchanged its service account token and reported its workloads, ie started using the full
    # federated experience.  A deploy token is never narrowed before this, see `Console.Federation.narrow/1`
    field :activated_at,       :utc_datetime_usec

    belongs_to :cluster, Cluster

    timestamps()
  end

  def for_cluster(query \\ __MODULE__, cluster_id) do
    from(f in query, where: f.cluster_id == ^cluster_id)
  end

  @doc "Whether the lease is still live at `now`"
  @spec lease_live?(t, DateTime.t) :: boolean
  def lease_live?(fed, now \\ DateTime.utc_now())
  def lease_live?(%__MODULE__{lease_expires_at: %DateTime{} = exp}, now),
    do: DateTime.compare(exp, now) == :gt
  def lease_live?(_, _), do: false

  @valid ~w(operator_namespace operator_sub issuer generation digest trusted_keys operator_keys lease_id lease_expires_at recovery pending workloads activated_at cluster_id)a
  @required ~w(operator_namespace operator_sub digest trusted_keys operator_keys lease_id lease_expires_at cluster_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_required(@required)
    |> foreign_key_constraint(:cluster_id)
    |> unique_constraint(:cluster_id)
  end
end
