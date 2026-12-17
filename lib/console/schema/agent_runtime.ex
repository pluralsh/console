defmodule Console.Schema.AgentRuntime do
  use Console.Schema.Base
  alias Console.Schema.{AgentRuntimeScmConnection, Cluster, PolicyBinding, ScmConnection, WorkbenchJob.Modes}
  alias Console.Deployments.{Policies.Rbac, Pr.Git}

  defenum Type, claude: 0, opencode: 1, gemini: 3, custom: 4, codex: 5, pi: 6

  defenum RunnerType, kubernetes: 0, devbox: 1

  schema "agent_runtimes" do
    field :name,                 :string
    field :type,                 Type
    field :runner_type,          RunnerType, default: :kubernetes
    belongs_to :devbox,          Console.Schema.Devbox
    belongs_to :snapshot,        Console.Schema.DevboxSnapshot
    field :default,              :boolean, default: false
    field :create_policy_id,     :binary_id
    field :allowed_repositories, {:array, :string}
    field :ai_proxy,             :boolean, default: false
    field :babysit_interval,     :integer
    # the namespace the operator runs this runtime's agent run pods in, reported by the operator
    field :target_namespace,     :string
    # the service account its pods run as, when the runtime's pod template chooses one
    field :target_service_account, :string

    embeds_one :model, Modes.Model, on_replace: :update

    belongs_to :cluster,    Cluster
    belongs_to :connection, ScmConnection

    # connections searched after `connection`, in order, for runs against repositories it doesn't serve
    has_many :scm_connections, AgentRuntimeScmConnection,
      foreign_key: :runtime_id,
      on_replace: :delete,
      preload_order: [asc: :position]

    has_many :create_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :create_policy_id

    timestamps()
  end

  def allowed_repository?(%__MODULE__{runner_type: :devbox, allowed_repositories: [_ | _] = allowed}, repo) do
    Enum.any?(allowed, &(Git.repository_key(&1) == Git.repository_key(repo)))
  end
  def allowed_repository?(%__MODULE__{allowed_repositories: [_ | _] = allowed}, repo) do
    Enum.any?(allowed, &(Git.normalize_url(&1) == Git.normalize_url(repo)))
  end
  def allowed_repository?(_, _), do: true

  def for_name(query \\ __MODULE__, name) do
    from(ar in query, where: ar.name == ^name)
  end

  def limit(query \\ __MODULE__, limit) do
    from(ar in query, limit: ^limit)
  end

  def for_type(query \\ __MODULE__, type) do
    from(ar in query, where: ar.type == ^type)
  end

  def for_user(query \\ __MODULE__, user) do
    Rbac.globally_readable(query, user, fn query, id, groups ->
      from(ar in query,
        left_join: b in PolicyBinding,
          on: b.policy_id == ar.create_policy_id,
        where: b.user_id == ^id or b.group_id in ^groups,
        distinct: true
      )
    end)
  end

  def for_cluster(query \\ __MODULE__, cluster_id) do
    from(ar in query, where: ar.cluster_id == ^cluster_id)
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(ar in query, order_by: ^order)
  end

  @valid ~w(name type runner_type devbox_id snapshot_id ai_proxy default allowed_repositories connection_id babysit_interval target_namespace target_service_account)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> cast_embed(:model, with: &Modes.model_changeset/2)
    |> foreign_key_constraint(:devbox_id)
    |> foreign_key_constraint(:snapshot_id)
    |> unique_constraint(:default, message: "only one default runtime can be set at once")
    |> unique_constraint(:name, name: :agent_runtimes_cluster_id_name_uniq_index, message: "a runtime with this name already exists for this cluster")
    |> foreign_key_constraint(:id, name: :workbenches, match: :prefix, message: "cannot delete due to workbenches referencing this agent runtime")
    |> validate_length(:name, max: 255)
    |> validate_required([:name, :type])
    |> put_new_change(:create_policy_id, &Ecto.UUID.generate/0)
    |> cast_assoc(:create_bindings)
    |> cast_assoc(:scm_connections)
  end
end
