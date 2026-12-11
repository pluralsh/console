defmodule Console.Schema.DeployToken do
  use Console.Schema.Base
  alias Console.Schema.{Cluster, TokenHash}

  @expiry [days: -7]

  schema "deploy_tokens" do
    # always `sha256:{digest}` after hashing, older rows may still hold the plaintext token
    field :token, :string

    belongs_to :cluster, Cluster

    timestamps()
  end

  def by_token(query \\ __MODULE__, token), do: TokenHash.by_token(query, token)

  def for_cluster(query \\ __MODULE__, cluster_id), do: from(dt in query, where: dt.cluster_id == ^cluster_id)

  def expired(query \\ __MODULE__) do
    expiry = Timex.now() |> Timex.shift(@expiry)
    from(dt in query, where: dt.inserted_at <= ^expiry)
  end

  @valid ~w(token cluster_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> update_change(:token, &TokenHash.digest/1)
    |> unique_constraint(:token)
    |> foreign_key_constraint(:cluster_id)
    |> validate_required(@valid)
  end
end
