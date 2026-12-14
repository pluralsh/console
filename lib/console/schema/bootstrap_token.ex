defmodule Console.Schema.BootstrapToken do
  use Console.Schema.Base
  alias Console.Schema.{User, Project, TokenHash}

  schema "bootstrap_tokens" do
    # stored as `sha256:{digest}`, older rows may still hold the plaintext token
    field :token,        :string
    # only set on a freshly created token, it is never persisted
    field :plain_token,  :string, virtual: true

    belongs_to :user,    User
    belongs_to :project, Project

    timestamps()
  end

  def by_token(query \\ __MODULE__, token), do: TokenHash.by_token(query, token)

  @valid ~w(user_id project_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:project_id)
    |> TokenHash.put_token(:token, :plain_token, fn -> "plrl-edge-#{Console.rand_alphanum(30)}" end)
    |> validate_required([:token | @valid])
  end
end
