defmodule Console.Schema.TemporaryCredentialCluster do
  use Console.Schema.Base
  alias Console.Schema.{Cluster, TemporaryCredential}

  schema "temporary_credential_clusters" do
    belongs_to :credential, TemporaryCredential
    belongs_to :cluster,    Cluster

    timestamps()
  end

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [:cluster_id])
    |> validate_required([:cluster_id])
    |> validate_uuids([:cluster_id])
    |> foreign_key_constraint(:cluster_id)
    |> unique_constraint([:credential_id, :cluster_id])
  end
end
