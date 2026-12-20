defmodule Console.Schema.TemporaryCredential do
  @moduledoc """
  A just in time kubernetes credential users can request: the `plrl:jit:*` group a jwt is minted with once enough
  approvers sign off, the clusters it can be used against and for how long.  Operators bind that group with
  kubernetes rbac, which stays inert until a request is fulfilled, see `Console.Deployments.TemporaryCredentials`.
  """
  use Console.Schema.Base
  alias Console.Schema.{PolicyBinding, User, Group, TemporaryCredentialCluster}

  @default_max_duration "1h"
  @group_re ~r/^plrl:jit:[a-zA-Z0-9][a-zA-Z0-9._:-]*$/

  schema "temporary_credentials" do
    field :name,                      :string
    field :description,               :string
    field :group_name,                :string
    field :duration,                  :string
    field :approvals_required,        :integer, default: 1
    field :allow_admin_self_approval, :boolean, default: false
    field :request_policy_id,         :binary_id
    field :approve_policy_id,         :binary_id

    has_many :clusters, TemporaryCredentialCluster,
      on_replace: :delete,
      foreign_key: :credential_id

    has_many :request_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :request_policy_id

    has_many :approve_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :approve_policy_id

    timestamps()
  end

  @doc "credentials a user can request or approve, admins see all of them"
  def for_user(query \\ __MODULE__, user)
  def for_user(query, %User{roles: %{admin: true}}), do: query
  def for_user(query, %User{id: id} = user) do
    groups = user_groups(user)
    from(c in query,
      left_join: r in assoc(c, :request_bindings),
      left_join: a in assoc(c, :approve_bindings),
      where: r.user_id == ^id or r.group_id in ^groups or a.user_id == ^id or a.group_id in ^groups,
      distinct: true
    )
  end

  @doc "credentials a user can approve requests of, admins can approve any"
  def approvable(query \\ __MODULE__, user)
  def approvable(query, %User{roles: %{admin: true}}), do: query
  def approvable(query, %User{id: id} = user) do
    groups = user_groups(user)
    from(c in query,
      join: a in assoc(c, :approve_bindings),
      where: a.user_id == ^id or a.group_id in ^groups,
      distinct: true
    )
  end

  def for_cluster(query \\ __MODULE__, cluster_id) do
    from(c in query,
      join: tc in assoc(c, :clusters),
      where: tc.cluster_id == ^cluster_id
    )
  end

  def search(query \\ __MODULE__, q) do
    from(c in query, where: ilike(c.name, ^"%#{q}%"))
  end

  def selected_ids(query \\ __MODULE__) do
    from(c in query, select: %{id: c.id})
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(c in query, order_by: ^order)
  end

  def preloaded(query \\ __MODULE__, preloads \\ [:request_bindings, :approve_bindings, clusters: :cluster]) do
    from(c in query, preload: ^preloads)
  end

  defp user_groups(%User{groups: groups}) when is_list(groups), do: Enum.map(groups, & &1.id)
  defp user_groups(_), do: []

  @doc "The longest a temporary credential's jwt may last, `CONSOLE_JIT_MAX_DURATION`, 1h unless configured"
  @spec max_duration() :: integer
  def max_duration() do
    with dur when is_binary(dur) <- Console.conf(:jit_max_duration),
         {:ok, secs} <- duration_seconds(dur) do
      secs
    else
      _ -> elem(duration_seconds(@default_max_duration), 1)
    end
  end

  @doc "A duration string in seconds"
  @spec duration_seconds(binary) :: {:ok, integer} | :error
  def duration_seconds(dur) when is_binary(dur) do
    case parse_duration(dur) do
      {:ok, d} -> {:ok, seconds(d)}
      _ -> :error
    end
  end
  def duration_seconds(_), do: :error

  @valid ~w(name description group_name duration approvals_required allow_admin_self_approval)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> cast_assoc(:clusters)
    |> cast_assoc(:request_bindings)
    |> cast_assoc(:approve_bindings)
    |> put_new_change(:request_policy_id, &Ecto.UUID.generate/0)
    |> put_new_change(:approve_policy_id, &Ecto.UUID.generate/0)
    |> validate_required([:name, :group_name, :duration, :approvals_required])
    |> validate_length(:name, max: 255)
    |> validate_length(:group_name, max: 255)
    |> validate_format(:group_name, @group_re, message: "must be a temporary credential group, named #{Group.jit_prefix()}{name}")
    |> validate_number(:approvals_required, greater_than_or_equal_to: 1, less_than_or_equal_to: 10)
    |> validate_duration()
    |> unique_constraint(:name)
  end

  defp validate_duration(cs) do
    max = max_duration()
    validate_change(cs, :duration, fn :duration, dur ->
      case duration_seconds(dur) do
        {:ok, secs} when secs > 0 and secs <= max -> []
        {:ok, _} -> [duration: "must be positive and at most #{max} seconds (CONSOLE_JIT_MAX_DURATION)"]
        :error -> [duration: "invalid duration, use eg 30m or 1h"]
      end
    end)
  end
end
