defmodule Console.Schema.RoleBinding do
  use Console.Schema.Base
  alias Console.Schema.{User, Group, Role}

  schema "role_bindings" do
    belongs_to :user, User
    belongs_to :role, Role
    belongs_to :group, Group

    timestamps()
  end

  @valid ~w(user_id group_id role_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:role_id)
    |> foreign_key_constraint(:group_id)
    |> unique_constraint([:role_id, :user_id])
    |> unique_constraint([:role_id, :group_id])
    |> foreign_key_constraint(:group_id, name: :role_bindings_group_jit_fkey, message: "temporary credential groups cannot be bound to roles")
  end
end
