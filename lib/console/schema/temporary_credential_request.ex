defmodule Console.Schema.TemporaryCredentialRequest do
  @moduledoc """
  A user's request for a temporary credential on one cluster.  It snapshots the credential's group, duration and
  required approvals when made, and is cancelled if the credential changes before it's fulfilled.  Its `external_id`
  is a high entropy handle for the approval link, which only identifies the request: approvers still log in and are
  authorized as usual.
  """
  use Console.Schema.Base
  alias Console.Schema.{User, Cluster, TemporaryCredential, TemporaryCredentialApproval}

  defenum Status, pending: 0, approved: 1, denied: 2, fulfilled: 3, cancelled: 4

  schema "temporary_credential_requests" do
    field :external_id,         :string
    field :reason,              :string
    field :status,              Status, default: :pending
    field :group_name,          :string
    field :duration,            :string
    field :approvals_required,  :integer
    field :pending_expires_at,  :utc_datetime_usec
    field :approved_at,         :utc_datetime_usec
    field :approval_expires_at, :utc_datetime_usec
    field :fulfilled_at,        :utc_datetime_usec
    field :expires_at,          :utc_datetime_usec

    belongs_to :credential, TemporaryCredential
    belongs_to :user,       User
    belongs_to :cluster,    Cluster

    has_many :approvals, TemporaryCredentialApproval, foreign_key: :request_id

    timestamps()
  end

  @doc "Whether a request's current step timed out: a pending one never got its approvals, an approved one wasn't fetched"
  @spec expired?(t, DateTime.t) :: boolean
  def expired?(req, now \\ DateTime.utc_now())
  def expired?(%__MODULE__{status: :pending, pending_expires_at: %DateTime{} = at}, now), do: DateTime.compare(at, now) != :gt
  def expired?(%__MODULE__{status: :approved, approval_expires_at: %DateTime{} = at}, now), do: DateTime.compare(at, now) != :gt
  def expired?(%__MODULE__{status: :fulfilled, expires_at: %DateTime{} = at}, now), do: DateTime.compare(at, now) != :gt
  def expired?(_, _), do: false

  def for_user(query \\ __MODULE__, user_id) do
    from(r in query, where: r.user_id == ^user_id)
  end

  def for_credential(query \\ __MODULE__, credential_id) do
    from(r in query, where: r.credential_id == ^credential_id)
  end

  def for_credentials(query \\ __MODULE__, credentials) do
    from(r in query,
      join: c in subquery(credentials),
      on: c.id == r.credential_id
    )
  end

  def for_cluster(query \\ __MODULE__, cluster_id) do
    from(r in query, where: r.cluster_id == ^cluster_id)
  end

  def for_status(query \\ __MODULE__, status) do
    from(r in query, where: r.status == ^status)
  end

  @doc "requests still in play: waiting on approvers, waiting to be fetched, or with a credential that hasn't expired"
  def live(query \\ __MODULE__, now \\ DateTime.utc_now()) do
    from(r in query,
      where: (r.status == ^:pending and r.pending_expires_at > ^now)
        or (r.status == ^:approved and r.approval_expires_at > ^now)
        or (r.status == ^:fulfilled and r.expires_at > ^now)
    )
  end

  @retention_days 7

  @doc "requests done with (lapsed, expired, denied or cancelled) for longer than a week, for the cron to prune"
  def expired(query \\ __MODULE__) do
    now = DateTime.utc_now()
    cutoff = Timex.shift(now, days: -@retention_days)
    live = live(__MODULE__, now) |> select([r], r.id)
    from(r in query, where: r.updated_at < ^cutoff and r.id not in subquery(live))
  end

  def open(query \\ __MODULE__) do
    from(r in query, where: r.status in ^[:pending, :approved])
  end

  def ordered(query \\ __MODULE__, order \\ [desc: :inserted_at]) do
    from(r in query, order_by: ^order)
  end

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [:credential_id, :user_id, :cluster_id, :reason, :group_name, :duration, :approvals_required, :pending_expires_at])
    |> put_new_change(:external_id, fn -> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false) end)
    |> validate_required([:credential_id, :user_id, :group_name, :duration, :approvals_required, :external_id])
    |> validate_length(:reason, max: 2_000)
    |> foreign_key_constraint(:credential_id)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:cluster_id)
    |> unique_constraint(:external_id)
  end

  def status_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [:status, :approved_at, :approval_expires_at, :fulfilled_at, :expires_at])
    |> validate_required([:status])
  end
end
