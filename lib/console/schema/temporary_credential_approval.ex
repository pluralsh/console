defmodule Console.Schema.TemporaryCredentialApproval do
  use Console.Schema.Base
  alias Console.Schema.{User, TemporaryCredentialRequest}

  defenum Decision, approve: 0, deny: 1

  schema "temporary_credential_approvals" do
    field :decision, Decision, default: :approve

    belongs_to :request, TemporaryCredentialRequest
    belongs_to :user,    User

    timestamps()
  end

  def for_request(query \\ __MODULE__, request_id) do
    from(a in query, where: a.request_id == ^request_id)
  end

  def approved(query \\ __MODULE__) do
    from(a in query, where: a.decision == ^:approve)
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :inserted_at]) do
    from(a in query, order_by: ^order)
  end

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [:request_id, :user_id, :decision])
    |> validate_required([:request_id, :user_id, :decision])
    |> foreign_key_constraint(:request_id)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint([:request_id, :user_id], message: "you have already responded to this request")
  end
end
