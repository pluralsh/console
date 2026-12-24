defmodule Console.Schema.Group do
  use Console.Schema.Base
  alias Console.Schema.{RoleBinding, GroupMember}

  schema "groups" do
    field :name,        :string
    field :description, :string
    field :global,      :boolean
    # a temporary credential's group (named `plrl:jit:*`), never with members, see `Console.Deployments.TemporaryCredentials`
    field :jit,         :boolean, default: false

    field :global_changed, :boolean, virtual: true
    # set only on a jit group a live temporary credential put in a user's groups, never stored, see
    # `Console.Deployments.TemporaryCredentials.elevate/1`: %{request_id, cluster_id, kubernetes, expires_at}
    field :elevation,      :map, virtual: true

    has_many :members, GroupMember
    has_many :role_bindings, RoleBinding

    timestamps()
  end

  def with_names(query \\ __MODULE__, names) when is_list(names) do
    from(g in query, where: g.name in ^names)
  end

  def search(query \\ __MODULE__, name) do
    from(g in query, where: ilike(g.name, ^"%#{name}%"))
  end

  @jit_prefix "plrl:jit:"

  @doc "The prefix of the groups only a temporary credential's jwt can carry"
  @spec jit_prefix() :: binary
  def jit_prefix(), do: @jit_prefix

  @doc """
  a user's groups without the elevations of theirs that expired or were ended, for anything checking permissions with
  them, however long the user's been held
  """
  @spec live([t], DateTime.t) :: [t]
  def live(groups, now \\ DateTime.utc_now())
  def live(groups, now) when is_list(groups) do
    Enum.reject(groups, fn
      %__MODULE__{elevation: %{expires_at: %DateTime{} = at, request_id: id}} ->
        DateTime.compare(at, now) != :gt or not Console.Deployments.TemporaryCredentials.live_request?(id)
      _ -> false
    end)
  end
  def live(groups, _), do: groups

  @doc "Whether a group name is a temporary credential's group"
  @spec jit_name?(any) :: boolean
  def jit_name?(@jit_prefix <> _), do: true
  def jit_name?(_), do: false

  def jit_in(query \\ __MODULE__, ids) do
    from(g in query, where: g.jit and g.id in ^ids)
  end

  def not_jit(query \\ __MODULE__) do
    from(g in query, where: not g.jit)
  end

  def global(query \\ __MODULE__) do
    from(g in query, where: g.global)
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(m in query, order_by: ^order)
  end

  @valid ~w(name description global)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> unique_constraint(:name)
    |> validate_required([:name])
    |> put_jit()
    |> check_constraint(:global, name: :groups_jit_not_global, message: "temporary credential groups cannot be global")
    |> foreign_key_constraint(:name, name: :group_members_group_jit_fkey, message: "a group with members cannot become a temporary credential group")
    |> foreign_key_constraint(:name, name: :role_bindings_group_jit_fkey, message: "a group bound to roles cannot become a temporary credential group")
    |> change_markers(global: :global_changed)
  end

  # the flag always follows the name, so the db's own check that they agree never fires on an ordinary write
  defp put_jit(cs) do
    case jit_name?(get_field(cs, :name)) do
      true ->
        cs
        |> put_change(:jit, true)
        |> validate_change(:global, fn
          :global, true -> [global: "temporary credential groups cannot be global"]
          _, _ -> []
        end)
      false -> put_change(cs, :jit, false)
    end
  end
end
