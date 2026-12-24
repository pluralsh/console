defmodule Console.Schema.WorkbenchJob do
  use Console.Schema.Base
  alias Console.Schema.{
    PolicyBinding,
    Workbench,
    WorkbenchEval,
    WorkbenchEvalResult,
    WorkbenchJobResult,
    WorkbenchJobActivity,
    WorkbenchJobAssociation,
    AIUsage,
    User,
    Alert,
    Issue,
    Cluster,
    PullRequest,
    Flow,
    ChatbotMessage,
    QueuedPrompt
  }
  alias Console.Deployments.Policies.Rbac

  # Mirrors billedTokenCount in the console UI: providers that report cached
  # tokens outside input_tokens still bill for them.
  defmacrop billed_tokens(usage) do
    quote do
      fragment(
        """
        greatest(
          coalesce((?->>'total_tokens')::bigint, 0),
          coalesce((?->>'input_tokens')::bigint, 0) +
          coalesce((?->>'output_tokens')::bigint, 0) +
          case
            when coalesce((?->>'cached_tokens')::bigint, 0) >
                 coalesce((?->>'input_tokens')::bigint, 0)
            then coalesce((?->>'cached_tokens')::bigint, 0)
            else 0
          end
        )
        """,
        unquote(usage),
        unquote(usage),
        unquote(usage),
        unquote(usage),
        unquote(usage),
        unquote(usage)
      )
    end
  end

  defmodule Modes do
    use Console.Schema.Base
    alias Console.Schema.DeploymentSettings.AIProvider

    embedded_schema do
      embeds_one :model, Model, on_replace: :update do
        field :provider, AIProvider
        field :model,    :string
      end

      field :plan,         :boolean
      field :verification, :boolean

      embeds_one :kubernetes, Kubernetes, on_replace: :update do
        field :update, :boolean, default: false
        field :delete, :boolean, default: false
        field :exec,   :boolean, default: false
        field :drain,  :boolean, default: false

        field :exclude_namespaces, {:array, :string}
        field :require_namespaces, {:array, :string}
      end

      # agent access to the workbench filesystem.  updates are on unless turned off, deletes are off unless
      # turned on; see WorkbenchJob.file_updates?/1 and file_deletes?/1
      embeds_one :filesystem, Filesystem, on_replace: :update do
        field :update, :boolean
        field :delete, :boolean
      end

      embeds_one :coding, Coding, on_replace: :update do
        field :babysit,  :boolean
        field :approval, :boolean
        field :review,   :boolean
      end

      embeds_one :budget, Budget, on_replace: :update do
        field :cost,   :float
        field :tokens, :integer
      end
    end

    def changeset(model, attrs) do
      model
      |> cast(attrs, [:plan, :verification])
      |> cast_embed(:model, with: &model_changeset/2)
      |> cast_embed(:coding, with: &coding_changeset/2)
      |> cast_embed(:budget, with: &budget_changeset/2)
      |> cast_embed(:kubernetes, with: &kubernetes_changeset/2)
      |> cast_embed(:filesystem, with: &filesystem_changeset/2)
    end

    def model_changeset(model, attrs) do
      model
      |> cast(attrs, [:provider, :model])
      |> validate_required([:provider, :model])
    end

    defp coding_changeset(model, attrs) do
      model
      |> cast(attrs, ~w(babysit approval review)a)
    end

    defp budget_changeset(model, attrs) do
      model
      |> cast(attrs, ~w(cost tokens)a)
    end

    defp filesystem_changeset(model, attrs) do
      model
      |> cast(attrs, ~w(update delete)a)
    end

    defp kubernetes_changeset(model, attrs) do
      model
      |> cast(attrs, ~w(update delete exec drain exclude_namespaces require_namespaces)a)
    end
  end

  defenum Status, pending: 0, running: 1, successful: 2, failed: 3, cancelled: 4, paused: 5
  defenum Type, job: 0, skill: 1

  defguard is_terminal(status) when status in ~w(successful failed cancelled)a

  schema "workbench_jobs" do
    field :status, Status, default: :pending
    field :type,   Type, default: :job
    field :prompt, :binary
    field :error,  :binary

    field :started_at,   :utc_datetime_usec
    field :completed_at, :utc_datetime_usec
    embeds_one :modes, Modes, on_replace: :update

    embeds_one :usage, AIUsage, on_replace: :update

    belongs_to :workbench,      Workbench
    belongs_to :user,           User
    belongs_to :alert,          Alert
    belongs_to :issue,          Issue
    belongs_to :flow,           Flow
    belongs_to :referenced_job, __MODULE__
    belongs_to :cluster,        Cluster
    # the temporary credential request this job runs elevated under, if its user opted in, see
    # `Console.Deployments.TemporaryCredentials.elevate/2`
    belongs_to :elevation,      Console.Schema.TemporaryCredentialRequest

    has_one  :result,          WorkbenchJobResult, on_replace: :update
    has_one  :eval_result,     WorkbenchEvalResult, on_replace: :update
    has_one  :chatbot_message, ChatbotMessage, on_replace: :update
    has_many :activities,      WorkbenchJobActivity, on_replace: :delete
    has_many :associations,    WorkbenchJobAssociation, on_replace: :delete
    has_many :dashboards,      through: [:associations, :dashboard]
    has_many :monitors,        through: [:associations, :monitor]
    has_many :pull_requests,   PullRequest, on_replace: :delete
    has_many :queued_prompts,  QueuedPrompt, on_replace: :delete
    has_many :attachments,     Console.Schema.Attachment, where: [workbench_job_activity_id: nil]

    timestamps()
  end

  def idle?(%__MODULE__{status: s}) when s in ~w(pending failed cancelled successful)a, do: true
  def idle?(%__MODULE__{updated_at: at, inserted_at: iat}) do
    Timex.now()
    |> Timex.shift(minutes: -1)
    |> Timex.after?(at || iat)
  end

  @pollable_statuses ~w(pending paused)a

  def pollable(query \\ __MODULE__) do
    from(j in query,
      where: j.status in @pollable_statuses,
      order_by: [asc: :inserted_at]
    )
  end

  def with_alert(query \\ __MODULE__) do
    from(j in query, where: not is_nil(j.alert_id))
  end

  def with_issue(query \\ __MODULE__) do
    from(j in query, where: not is_nil(j.issue_id))
  end

  def for_workbench(query \\ __MODULE__, workbench_id) do
    from(j in query, where: j.workbench_id == ^workbench_id)
  end

  @doc """
  Case-insensitive substring match on the prompt. It's a binary column and decoding it (`convert_from`)
  fails the whole query on invalid UTF-8, so it's matched without decoding: through its escaped ASCII
  form, and byte-for-byte for anything else (e.g. non-ASCII text).
  """
  def search(query \\ __MODULE__, q) do
    like = "%#{escape_like(q)}%"
    from(j in query,
      where: fragment("encode(?, 'escape') ILIKE ?", j.prompt, ^like) or
        fragment("position(convert_to(?, 'UTF8') in ?) > 0", ^q, j.prompt)
    )
  end

  defp escape_like(q), do: String.replace(q, ["\\", "%", "_"], &"\\#{&1}")

  def for_cluster(query \\ __MODULE__, cluster_id) do
    from(j in query, where: j.cluster_id == ^cluster_id)
  end

  def inserted_since(query \\ __MODULE__, %DateTime{} = since) do
    from(j in query, where: j.inserted_at >= ^since)
  end

  def for_status(query \\ __MODULE__, status) do
    from(j in query, where: j.status == ^status)
  end

  def for_statuses(query \\ __MODULE__, statuses) do
    from(j in query, where: j.status in ^statuses)
  end

  def for_user_ids(query \\ __MODULE__, ids) do
    from(j in query, where: j.user_id in ^ids)
  end

  def inserted_after(query \\ __MODULE__, ts)
  def inserted_after(query, nil), do: query
  def inserted_after(query, ts), do: from(j in query, where: j.inserted_at >= ^ts)

  @doc """
  Jobs with at least one pull request in one of the given states, `:none` matching jobs without any pull requests.
  """
  def for_pr_states(query \\ __MODULE__, states) do
    {none, statuses} = Enum.split_with(states, &(&1 == :none))
    with_prs = PullRequest.for_statuses(statuses) |> PullRequest.workbench_job_ids()

    case none do
      [] -> from(j in query, where: j.id in subquery(with_prs))
      _ -> from(j in query, where: j.id in subquery(with_prs) or j.id not in subquery(pr_job_ids()))
    end
  end

  def without_pull_requests(query \\ __MODULE__) do
    from(j in query, where: j.id not in subquery(pr_job_ids()))
  end

  defp pr_job_ids(), do: PullRequest.for_workbench_jobs() |> PullRequest.workbench_job_ids()

  def count_by_status(query \\ __MODULE__) do
    from(j in query, group_by: j.status, select: %{status: j.status, count: count(j.id)})
  end

  def count_by_pr_state(query \\ __MODULE__) do
    from(j in query,
      join: pr in assoc(j, :pull_requests),
      group_by: pr.status,
      select: %{state: pr.status, count: count(j.id, :distinct)}
    )
  end

  def for_monitor(query \\ __MODULE__, monitor_id) do
    from(j in query,
      join: a in assoc(j, :alert),
      where: a.monitor_id == ^monitor_id
    )
  end

  def for_flow(query \\ __MODULE__, flow_id) do
    from(j in query, where: j.flow_id == ^flow_id)
  end

  def workbench_usage(query \\ Workbench, period) do
    from(w in query,
      join: r in subquery(avg_workbench_usage(query, period)),
      on: w.id == r.workbench_id,
      select: %{
        workbench: w,
        timestamp: r.timestamp,
        input_tokens: r.input_tokens,
        output_tokens: r.output_tokens,
        total_tokens: r.total_tokens,
        total_cost: r.total_cost
      },
      order_by: [asc: r.timestamp]
    )
  end

  defp avg_workbench_usage(query, period) do
    period = normalize_period(period)
    {lookback_value, lookback_unit} = lookback_window(period)

    from(j in __MODULE__,
      join: w in subquery(query),
        on: w.id == j.workbench_id,
      where: j.inserted_at >= ago(^lookback_value, ^lookback_unit),
      group_by: [w.id, 2],
      select: %{
        workbench_id: w.id,
        timestamp: fragment("date_trunc(?, ?) at time zone 'UTC'", ^period, j.inserted_at),
        input_tokens: fragment("sum(coalesce((?->>'input_tokens')::integer, 0))", j.usage),
        output_tokens: fragment("sum(coalesce((?->>'output_tokens')::integer, 0))", j.usage),
        total_tokens: fragment("?::bigint", sum(billed_tokens(j.usage))),
        total_cost: fragment("sum(coalesce((?->>'total_cost')::double precision, 0.0))", j.usage)
      },
      order_by: [asc: 2]
    )
  end

  def total_tokens(query \\ Workbench) do
    from(j in __MODULE__,
      join: w in subquery(query),
        on: w.id == j.workbench_id,
      select: fragment("coalesce(?, 0)::bigint", sum(billed_tokens(j.usage)))
    )
  end

  def for_user(query \\ __MODULE__, %User{} = user) do
    Rbac.globally_readable(query, user, fn query, id, groups ->
      from(j in query,
        join: w in assoc(j, :workbench),
        join: p in assoc(w, :project),
        left_join: b in PolicyBinding,
          on: b.policy_id == w.read_policy_id or b.policy_id == w.write_policy_id
                or b.policy_id == p.read_policy_id or b.policy_id == p.write_policy_id,
        where: b.user_id == ^id or b.group_id in ^groups,
        distinct: true
      )
    end)
  end

  def for_stack_run(query \\ __MODULE__, stack_run_id) do
    from(j in query,
      join: pr in assoc(j, :pull_requests),
      join: sr in assoc(pr, :stack_run),
      where: sr.id == ^stack_run_id
    )
  end

  def ordered(query \\ __MODULE__, order \\ [desc: :inserted_at]) do
    from(j in query, order_by: ^order)
  end

  def expired(query \\ __MODULE__) do
    from(j in query, where: j.inserted_at < ago(3, "month"))
  end

  def preloaded(query \\ __MODULE__, preloads \\ [:result]) do
    from(j in query, preload: ^preloads)
  end

  def requires_backfill(query \\ __MODULE__) do
    from(j in query, where: is_nil(j.knowledge_updated_at) and j.type == ^:job)
  end

  def resolved(query \\ __MODULE__) do
    from(j in query,
      left_join: pr in ^PullRequest.for_status(:merged),
        on: pr.workbench_job_id == j.id,
      where: not is_nil(pr.id) and j.type == ^:job,
      select: j,
      distinct: true
    )
  end

  @indexable_statuses ~w(successful failed cancelled)a

  def indexable(query \\ __MODULE__) do
    from(j in query, where: j.status in ^@indexable_statuses and j.type == ^:job)
  end

  def missing_evals(query \\ __MODULE__) do
    from(j in query,
      join: e in WorkbenchEval,
        on: e.workbench_id == j.workbench_id,
      left_join: r in WorkbenchEvalResult,
        on: r.workbench_eval_id == e.id and r.workbench_job_id == j.id,
      where: j.inserted_at >= e.inserted_at and j.type == ^:job and j.status == ^:successful,
      where: is_nil(r.id),
      select: j,
      distinct: true
    )
  end

  @valid ~w(status type prompt workbench_id error user_id started_at completed_at alert_id issue_id referenced_job_id flow_id cluster_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> sanitize_text([:prompt, :error])
    |> cast_assoc(:result)
    |> cast_assoc(:chatbot_message)
    |> cast_embed(:modes)
    |> cast_embed(:usage)
    |> foreign_key_constraint(:workbench_id)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:alert_id)
    |> foreign_key_constraint(:issue_id)
    |> foreign_key_constraint(:referenced_job_id)
    |> foreign_key_constraint(:flow_id)
    |> foreign_key_constraint(:cluster_id)
    |> validate_required([:status, :workbench_id, :user_id])
  end

  def objective(%__MODULE__{result: %{objective: objective}}) when is_binary(objective) and byte_size(objective) > 0,
    do: objective
  def objective(%__MODULE__{prompt: prompt}), do: prompt

  def coding_review?(%__MODULE__{modes: %{coding: %{review: true}}}), do: true
  def coding_review?(_), do: false

  @doc """
  Whether agents may create, overwrite, append to, move or rename files in the workbench filesystem.  On unless the
  modes turn it off.  Takes a job or its (or a workbench's) modes.
  """
  @spec file_updates?(t | map | nil) :: boolean
  def file_updates?(%__MODULE__{modes: modes}), do: file_updates?(modes)
  def file_updates?(%{filesystem: %{update: false}}), do: false
  def file_updates?(_), do: true

  @doc "Whether agents may delete files or directories from the workbench filesystem.  Off unless the modes turn it on."
  @spec file_deletes?(t | map | nil) :: boolean
  def file_deletes?(%__MODULE__{modes: modes}), do: file_deletes?(modes)
  def file_deletes?(%{filesystem: %{delete: true}}), do: true
  def file_deletes?(_), do: false

  def update_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, [])
    |> cast_assoc(:result)
    |> cast_assoc(:chatbot_message)
  end
end

defmodule Console.Schema.WorkbenchJob.Mini do
  alias Console.Schema.WorkbenchJob

  @type t :: %__MODULE__{
    id: binary,
    status: binary,
    prompt: binary,
    objective: binary,
    conclusion: binary,
    criticism: binary,
    topology: binary,
    activities: [%{prompt: binary, type: binary, status: binary}],
    pull_requests: [%{title: binary, url: binary, body: binary}]
  }

  @derive Jason.Encoder
  @derive Torque.Encoder

  defstruct [:id, :status, :prompt, :objective, :conclusion, :criticism, :topology, :activities, :pull_requests]

  def new(%WorkbenchJob{} = job) do
    job = Console.Repo.preload(job, [:result, :activities, :pull_requests])
    %__MODULE__{
      id: job.id,
      status: job.status,
      prompt: job.prompt,
      objective: WorkbenchJob.objective(job),
      conclusion: job.result && job.result.conclusion,
      criticism: job.result && job.result.criticism,
      topology: job.result && job.result.topology,
      activities: Enum.map(job.activities, & %{prompt: &1.prompt, type: &1.type, status: &1.status}),
      pull_requests: Enum.map(job.pull_requests, & %{title: &1.title, url: &1.url, body: &1.body}),
    }
  end

  def new(%{} = attrs) do
    %__MODULE__{
      id: attrs["id"],
      status: attrs["status"],
      prompt: attrs["prompt"],
      objective: attrs["objective"],
      conclusion: attrs["conclusion"],
      criticism: attrs["criticism"],
      topology: attrs["topology"],
      activities: Enum.map(attrs["activities"], & %{prompt: &1["prompt"], type: &1["type"], status: &1["status"]}),
      pull_requests: Enum.map(attrs["pull_requests"], & %{title: &1["title"], url: &1["url"], body: &1["body"]}),
    }
  end

  def prompt_job(%__MODULE__{} = mini) do
    %{
      prompt: mini.prompt,
      objective: mini.objective,
      result: %{
        objective: mini.objective,
        conclusion: mini.conclusion,
        criticism: mini.criticism,
        topology: mini.topology
      },
      activities: mini.activities,
      pull_requests: mini.pull_requests
    }
  end

  @doc """
  Coerces a workbench job status from vector-store decode (string or atom) into the
  schema enum value used by GraphQL.
  """
  @spec normalize_status(term) :: WorkbenchJob.Status.t() | nil
  def normalize_status(status) do
    case WorkbenchJob.Status.cast(status) do
      {:ok, status} -> status
      :error -> nil
    end
  end
end
