defmodule Console.Schema.Workbench do
  use Console.Schema.Base
  use Waffle.Ecto.Schema
  alias Console.Schema.{
    Project,
    Service,
    GitRepository,
    AgentRuntime,
    WorkbenchJob,
    WorkbenchToolAssociation,
    WorkbenchWebhook,
    WorkbenchChatbot,
    WorkbenchCron,
    WorkbenchPrompt,
    WorkbenchSkill,
    WorkbenchKnowledge,
    WorkbenchEval,
    Dashboard,
    PolicyBinding,
    WorkbenchPolicy,
    FlowWorkbench,
    User,
    AgentRun,
    Alert,
    WorkbenchDevbox,
    DevboxInstance
  }
  alias Console.Deployments.Policies.Rbac
  alias Console.Uploads.Type

  defenum BudgetUnit, dollar: 0, token: 1

  defmodule Budget do
    @moduledoc """
    Token bucket based budget tracking for workbenches.  Should always be updated atomically via the Workbenches service module.
    """
    use Console.Schema.Base

    @minutes_per_month 30 * 24 * 60
    @minutes_per_hour 60

    embedded_schema do
      field :enabled,      :boolean
      field :maximum,      :float
      field :min_free,     :float
      field :unit,         Console.Schema.Workbench.BudgetUnit
      field :last,         :float
      field :last_updated, :utc_datetime_usec
    end

    @valid ~w(enabled maximum unit last last_updated min_free)a

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, @valid)
      |> validate_required([:maximum, :unit])
      |> put_new_change(:min_free, fn -> min_free(attrs) end)
    end

    @doc """
    Returns the amount currently in the bucket, including elapsed refill time.
    """
    def total_available(%__MODULE__{maximum: maximum} = budget, now \\ DateTime.utc_now())
        when is_number(maximum) do
      available =
        (budget.last || maximum) +
          refill_rate(maximum) * elapsed_minutes(budget.last_updated, now)

      min(available, maximum)
    end

    @doc """
    Consumes an amount from the bucket after lazily applying its refill.
    """
    def consume(budget, quantity, now \\ DateTime.utc_now())
    def consume(%__MODULE__{enabled: true} = budget, quantity, now)
        when is_number(quantity) and quantity >= 0 do
      %{budget | last: total_available(budget, now) - quantity, last_updated: now}
    end
    def consume(%__MODULE__{} = budget, _quantity, _now), do: budget

    @doc """
    Returns whether the budget can accept new work.
    """
    def available?(budget, now \\ DateTime.utc_now())
    def available?(%__MODULE__{enabled: true} = budget, now) do
      total_available(budget, now) > (budget.min_free || 0)
    end
    def available?(%__MODULE__{}, _now), do: true

    defp min_free(attrs) do
      with {:free, nil} <- {:free, Map.get(attrs, :min_free)},
           max when is_number(max) <- Map.get(attrs, :maximum) do
        max * @minutes_per_hour / @minutes_per_month
      else
        {:free, free} when is_number(free) -> free
        _ -> nil
      end
    end

    defp refill_rate(maximum), do: maximum / @minutes_per_month
    defp elapsed_minutes(nil, _now), do: 0
    defp elapsed_minutes(last_updated, now), do: max(DateTime.diff(now, last_updated, :second) / 60, 0)
  end

  schema "workbenches" do
    field :name,           :string
    field :description,    :string
    field :system_prompt,  :binary
    field :memory,         Type

    embeds_one :configuration, Configuration, on_replace: :update do
      embeds_one :infrastructure, Infrastructure, on_replace: :update do
        field :self_service,    :boolean, default: false
        field :services,        :boolean, default: true
        field :stacks,          :boolean, default: true
        field :kubernetes,      :boolean, default: true
        field :pod_logs,        :boolean
        field :vulnerabilities, :boolean
        field :sentinels,       :boolean, default: true
      end

      embeds_one :observability, Observability, on_replace: :update do
        field :logs,    :boolean
        field :metrics, :boolean
      end

      embeds_one :coding, Coding, on_replace: :update do
        field :mode,               AgentRun.Mode
        field :enable_babysitting, :boolean
        field :repositories,       {:array, :string}
      end

      embeds_one :devbox, Devbox, on_replace: :update do
        field :max_snapshots, :integer
        field :max_deferral,  :integer
        field :allow_subscription_credentials, :boolean, default: false
      end

      embeds_one :sandbox, Sandbox, on_replace: :update do
        field :memory, :string
      end
    end

    embeds_one :modes, WorkbenchJob.Modes, on_replace: :update
    embeds_one :budget, Budget, on_replace: :update

    embeds_one :skills, Skills, on_replace: :update do
      embeds_one :ref, Service.Git, on_replace: :update
      field :files, {:array, :string}
    end

    field :read_policy_id,  :binary_id
    field :write_policy_id, :binary_id

    has_many :read_bindings, PolicyBinding,
      on_replace:  :delete,
      foreign_key: :policy_id,
      references:  :read_policy_id
    has_many :write_bindings, PolicyBinding,
      on_replace:  :delete,
      foreign_key: :policy_id,
      references:  :write_policy_id

    belongs_to :project,       Project
    belongs_to :repository,    GitRepository
    belongs_to :agent_runtime, AgentRuntime
    belongs_to :bot_user,      User, foreign_key: :bot_user_id

    has_many :tool_associations,   WorkbenchToolAssociation, on_replace: :delete
    has_many :jobs,                WorkbenchJob,             on_replace: :delete
    has_many :webhooks,            WorkbenchWebhook,         on_replace: :delete
    has_many :workbench_chatbots,  WorkbenchChatbot,         on_replace: :delete
    has_many :crons,               WorkbenchCron,            on_replace: :delete
    has_many :prompts,             WorkbenchPrompt,          on_replace: :delete
    has_many :flows_workbenches,   FlowWorkbench,            on_replace: :delete
    has_many :workbench_skills,    WorkbenchSkill,           on_replace: :delete
    has_many :workbench_knowledge, WorkbenchKnowledge,       on_replace: :delete
    has_many :workbench_policies,  WorkbenchPolicy,          on_replace: :delete
    has_many :dashboards,          Dashboard,                on_replace: :delete
    has_many :alerts,              Alert
    has_many :workbench_devboxes,  WorkbenchDevbox
    has_many :devbox_instances,    DevboxInstance

    has_one :eval,                 WorkbenchEval

    has_many :tools, through: [:tool_associations, :tool]
    has_many :policies, through: [:workbench_policies, :policy]
    has_many :devboxes, through: [:workbench_devboxes, :devbox]

    timestamps()
  end

  def for_project(query \\ __MODULE__, project_id) do
    from(w in query, where: w.project_id == ^project_id)
  end

  def for_repository(query \\ __MODULE__, repository_id) do
    from(w in query, where: w.repository_id == ^repository_id)
  end

  def for_agent_runtime(query \\ __MODULE__, runtime_id) do
    from(w in query, where: w.agent_runtime_id == ^runtime_id)
  end

  def search(query \\ __MODULE__, q) do
    from(w in query, where: ilike(w.name, ^"%#{q}%"))
  end

  def stream(query \\ __MODULE__), do: ordered(query, asc: :id)

  def preloaded(query \\ __MODULE__, preloads \\ [:project, :tools]),
    do: from(w in query, preload: ^preloads)

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(w in query, order_by: ^order)
  end

  def ordered_by_favorites(query, [], dir), do: ordered(query, [{dir, :name}])
  def ordered_by_favorites(query, ids, dir) do
    from(w in query,
      order_by: [
        {:asc, fragment("CASE WHEN ? THEN 0 ELSE 1 END", w.id in ^ids)},
        {^dir, w.name}
      ]
    )
  end

  def ids(query \\ __MODULE__) do
    from(w in query, select: w.id)
  end

  def by_ids(query) do
    from(w in __MODULE__, where: w.id in subquery(ids(query)))
  end

  def for_user(query \\ __MODULE__, user)
  def for_user(query, %User{} = user) do
    Rbac.globally_readable(query, user, fn query, id, groups ->
      from(w in query,
        join: p in assoc(w, :project),
        left_join: b in PolicyBinding,
          on: b.policy_id == w.read_policy_id or b.policy_id == w.write_policy_id
                or b.policy_id == p.read_policy_id or b.policy_id == p.write_policy_id,
        where: b.user_id == ^id or b.group_id in ^groups,
        distinct: true
      )
    end)
  end
  def for_user(query, _), do: from(w in query, where: false)

  def for_writer(query \\ __MODULE__, user)
  def for_writer(query, %User{} = user) do
    Rbac.globally_writable(query, user, fn query, id, groups ->
      from(w in query,
        join: p in assoc(w, :project),
        left_join: b in PolicyBinding,
          on: b.policy_id == w.write_policy_id or b.policy_id == p.write_policy_id,
        where: b.user_id == ^id or b.group_id in ^groups,
        distinct: true
      )
    end)
  end
  def for_writer(query, _), do: from(w in query, where: false)

  @valid ~w(name description system_prompt project_id repository_id agent_runtime_id bot_user_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> cast_attachments(attrs, [:memory])
    |> cast_assoc(:workbench_skills)
    |> cast_assoc(:read_bindings)
    |> cast_assoc(:write_bindings)
    |> cast_assoc(:tool_associations)
    |> cast_embed(:modes)
    |> cast_embed(:skills, with: &skills_changeset/2)
    |> cast_embed(:configuration, with: &configuration_changeset/2)
    |> default_infrastructure()
    |> cast_embed(:budget)
    |> unique_constraint(:name)
    |> foreign_key_constraint(:project_id)
    |> foreign_key_constraint(:repository_id)
    |> foreign_key_constraint(:agent_runtime_id)
    |> foreign_key_constraint(:bot_user_id)
    |> put_new_change(:read_policy_id, &Ecto.UUID.generate/0)
    |> put_new_change(:write_policy_id, &Ecto.UUID.generate/0)
    |> validate_required([:name])
  end

  # only new workbenches get the default infrastructure tools, so existing ones aren't silently granted them
  defp default_infrastructure(%Ecto.Changeset{data: %__MODULE__{id: nil}} = cs) do
    case get_field(cs, :configuration) do
      nil ->
        put_embed(cs, :configuration, %__MODULE__.Configuration{infrastructure: %__MODULE__.Configuration.Infrastructure{}})
      %{infrastructure: nil} = conf ->
        put_embed(cs, :configuration, %{conf | infrastructure: %__MODULE__.Configuration.Infrastructure{}})
      _ -> cs
    end
  end
  defp default_infrastructure(cs), do: cs

  def rbac_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [])
    |> cast_assoc(:read_bindings)
    |> cast_assoc(:write_bindings)
  end

  def skills_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(files)a)
    |> cast_embed(:ref)
    |> validate_required([:ref])
  end

  def configuration_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [])
    |> cast_embed(:infrastructure, with: &infrastructure_changeset/2)
    |> cast_embed(:coding, with: &coding_changeset/2)
    |> cast_embed(:observability, with: &observability_changeset/2)
    |> cast_embed(:devbox, with: &devbox_changeset/2)
    |> cast_embed(:sandbox, with: &sandbox_changeset/2)
  end

  @default_sandbox_memory "250Mi"
  @max_sandbox_memory "1Gi"
  @min_sandbox_memory "16Mi"

  @doc "The memory limit applied to python sandboxes when a workbench doesn't override it"
  def default_sandbox_memory(), do: @default_sandbox_memory

  @doc "The python sandbox memory limit for a workbench, in bytes"
  @spec sandbox_memory(t | nil) :: integer
  def sandbox_memory(%__MODULE__{configuration: %{sandbox: %{memory: mem}}}) when is_binary(mem) do
    case parse_sandbox_memory(mem) do
      {:ok, bytes} -> bytes
      _ -> sandbox_memory(nil)
    end
  end
  def sandbox_memory(_) do
    {:ok, bytes} = parse_sandbox_memory(@default_sandbox_memory)
    bytes
  end

  # parsed as an integer, since float parsing (eg Kube.Resource.memory/1) overflows on very long inputs
  defp parse_sandbox_memory(mem) do
    case Regex.run(~r/^([1-9][0-9]*)(Ki|Mi|Gi|k|M|G)$/, mem) do
      [_, num, unit] -> {:ok, String.to_integer(num) * memory_multiplier(unit)}
      _ -> {:error, :format}
    end
  end

  defp memory_multiplier("k"), do: 1000
  defp memory_multiplier("M"), do: 1000 * 1000
  defp memory_multiplier("G"), do: 1000 * 1000 * 1000
  defp memory_multiplier("Ki"), do: 1024
  defp memory_multiplier("Mi"), do: 1024 * 1024
  defp memory_multiplier("Gi"), do: 1024 * 1024 * 1024

  def sandbox_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(memory)a)
    |> validate_change(:memory, fn :memory, mem ->
      {:ok, min} = parse_sandbox_memory(@min_sandbox_memory)
      {:ok, max} = parse_sandbox_memory(@max_sandbox_memory)
      case parse_sandbox_memory(mem) do
        {:ok, bytes} when bytes >= min and bytes <= max -> []
        {:ok, _} -> [memory: "must be between #{@min_sandbox_memory} and #{@max_sandbox_memory}"]
        _ -> [memory: "must be a kubernetes memory quantity like #{@default_sandbox_memory} or 1Gi"]
      end
    end)
  end

  def devbox_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(max_snapshots max_deferral allow_subscription_credentials)a)
    |> validate_number(:max_snapshots, greater_than: 0)
    |> validate_number(:max_deferral, greater_than: 0)
  end

  def infrastructure_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(self_service services stacks kubernetes pod_logs vulnerabilities sentinels)a)
  end

  def coding_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(mode repositories enable_babysitting)a)
  end

  def observability_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(logs metrics)a)
  end
end
