defmodule Console.Schema.AgentRun do
  use Console.Schema.Base
  alias Console.Schema.{
    AgentRuntime,
    AgentMessage,
    AgentPrompt,
    User,
    Flow,
    NamespacedName,
    PullRequest,
    AgentSession,
    AgentRunUpload,
    AIUsage,
    WorkbenchJobActivityAgentRun,
    WorkbenchJobActivity
  }

  @expiry 14

  defenum Status,   pending: 0, running: 1, successful: 2, failed: 3, cancelled: 4, babysitting: 5, pending_approval: 6
  defenum Mode,     analyze: 0, write: 1, review: 2
  defenum Language, javascript: 0, python: 1, java: 2, cpp: 3, csharp: 4, go: 5, ruby: 6, php: 7, terraform: 8
  defenum ReviewDepth, low: 0, medium: 1, high: 2

  defguard is_terminal(status) when status in ~w(successful failed cancelled)a

  schema "agent_runs" do
    field :runner_type,      AgentRuntime.RunnerType, default: :kubernetes
    belongs_to :devbox_instance, Console.Schema.DevboxInstance
    belongs_to :devbox_instance_session, Console.Schema.DevboxInstanceSession
    field :status,           Status
    field :language,         Language
    field :language_version, :string
    field :mode,             Mode, default: :write
    field :review_depth,     ReviewDepth, default: :medium
    field :shared,           :boolean, default: false
    field :babysit,          :boolean, default: false
    field :babysit_interval, :integer
    field :prompt,           :binary
    field :repository,       :string
    field :branch,           :string
    field :head_branch,      :string
    field :error,            :binary
    field :followup,         :boolean, default: false
    field :pending_prompt_id, :binary_id
    field :followup_pr_url,  :string
    field :check_id,         :string
    field :consumed,         :binary_id
    field :approval,         :boolean, default: false
    field :approved_at,      :utc_datetime_usec

    field :tool, :map, virtual: true
    field :activity, :map, virtual: true

    embeds_one :pod_reference, NamespacedName, on_replace: :update

    # what the operator registered for the run's pods, see `Console.Federation.Registry`
    embeds_one :pod_identity, Console.Schema.PodIdentity, on_replace: :update

    embeds_one :usage, AIUsage, on_replace: :update

    embeds_many :skills, Skill, on_replace: :delete do
      field :name,        :string
      field :description, :string
      field :contents,    :string
    end

    embeds_many :todos, Todo, on_replace: :delete do
      field :title,       :string
      field :description, :string
      field :done,        :boolean, default: false
    end

    embeds_one :analysis, Analysis, on_replace: :update do
      field :summary,  :string
      field :analysis, :string
      field :bullets,  {:array, :string}
    end

    belongs_to :runtime, AgentRuntime
    belongs_to :user,    User
    belongs_to :flow,    Flow
    belongs_to :session, AgentSession

    has_many :activity_associations, WorkbenchJobActivityAgentRun, preload_order: [desc: :inserted_at, desc: :id]
    # The view exposes only the latest association, so preloads stay singular after a continuation.
    has_one :workbench_job_link, Console.Schema.AgentRunWorkbenchJob, foreign_key: :agent_run_id
    has_one :workbench_job, through: [:workbench_job_link, :workbench_job]

    has_many :pull_requests, PullRequest
    has_many :messages,      AgentMessage, on_replace: :delete
    has_many :prompts,       AgentPrompt, on_replace: :delete
    has_many :attachments,   Console.Schema.Attachment, where: [agent_prompt_id: nil]
    has_one  :upload,        AgentRunUpload

    timestamps()
  end

  # A Workbench turn can finish before the harness exits.
  def workbench_complete?(%__MODULE__{status: status, pending_prompt_id: id}) when not is_nil(id) and not is_terminal(status), do: false
  def workbench_complete?(%__MODULE__{mode: :analyze, status: :running, analysis: %__MODULE__.Analysis{}}), do: true
  def workbench_complete?(%__MODULE__{status: status}), do: is_terminal(status) or status == :babysitting

  def for_runtime(query \\ __MODULE__, runtime_id) do
    from(ar in query, where: ar.runtime_id == ^runtime_id)
  end

  def for_user(query \\ __MODULE__, user_id) do
    from(ar in query, where: ar.user_id == ^user_id)
  end

  def for_session(query \\ __MODULE__, session_id) do
    from(ar in query, where: ar.session_id == ^session_id)
  end

  def cluster_id(query \\ __MODULE__, id) do
    from(ar in query,
      join: rt in assoc(ar, :runtime),
      where: ar.id == ^id,
      select: rt.cluster_id
    )
  end

  def for_status(query \\ __MODULE__, status) do
    from(ar in query, where: ar.status == ^status)
  end

  def for_workbench(query, workbench_id) do
    links = from(link in WorkbenchJobActivityAgentRun,
      join: activity in assoc(link, :workbench_job_activity),
      join: job in assoc(activity, :workbench_job),
      where: job.workbench_id == ^workbench_id,
      select: link.agent_run_id
    )
    from(ar in query, where: ar.id in subquery(links))
  end

  def for_pr_url(query, url) do
    from(ar in query,
      left_join: pr in assoc(ar, :pull_requests),
      where: ar.mode != :review and (pr.url == ^url or ar.followup_pr_url == ^url),
      distinct: true
    )
  end

  # Only the job currently using a run can cancel it.
  def for_workbench_job(query \\ __MODULE__, job_id) do
    latest = from(link in WorkbenchJobActivityAgentRun,
      distinct: link.agent_run_id,
      order_by: [asc: link.agent_run_id, desc: link.inserted_at, desc: link.id]
    )
    from(ar in query,
      join: link in subquery(latest), on: link.agent_run_id == ar.id,
      join: activity in WorkbenchJobActivity, on: activity.id == link.workbench_job_activity_id,
      where: activity.workbench_job_id == ^job_id
    )
  end

  def expired(query \\ __MODULE__) do
    expired = Timex.now() |> Timex.shift(days: -@expiry)
    from(ar in query,
      left_join: i in assoc(ar, :devbox_instance),
      where: ar.inserted_at < ^expired and (is_nil(i.id) or i.status in [:completed, :cancelled, :failed])
    )
  end

  def ordered(query \\ __MODULE__, order \\ [desc: :inserted_at]) do
    from(ar in query, order_by: ^order)
  end

  @valid ~w(status language consumed approval approved_at language_version shared babysit babysit_interval prompt repository runtime_id user_id flow_id session_id mode branch head_branch error followup followup_pr_url review_depth check_id pending_prompt_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> foreign_key_constraint(:session_id)
    |> foreign_key_constraint(:runtime_id)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:flow_id)
    |> validate_repository()
    |> validate_branch()
    |> validate_followup_mode()
    |> cast_embed(:pod_reference)
    |> cast_embed(:usage)
    |> cast_embed(:todos, with: &todo_changeset/2)
    |> cast_embed(:analysis, with: &analysis_changeset/2)
    |> cast_embed(:skills, with: &skill_changeset/2)
    |> validate_required(~w(status prompt repository runtime_id user_id mode)a)
  end

  def todo_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(title description done)a)
    |> validate_required(~w(title description)a)
  end

  defp analysis_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(summary analysis bullets)a)
    |> validate_required(~w(summary analysis)a)
  end

  defp skill_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(name description contents)a)
    |> validate_required(~w(name contents)a)
  end

  def validate_repository(cs, field \\ :repository) do
    validate_change(cs, field, fn
      ^field, "ssh://" <> _ -> []
      ^field, "git@" <> _ -> []
      ^field, "https://" <> _ -> []
      ^field, _ -> [{field, "must be a valid https or ssh git clone URL (e.g. https://github.com/pluralsh/plural.git or git@github.com:pluralsh/plural.git)"}]
    end)
  end

  def validate_followup_mode(cs) do
    case {get_field(cs, :mode), get_field(cs, :followup)} do
      {:review, true} -> add_error(cs, :followup, "cannot be enabled in review mode")
      _ -> cs
    end
  end

  @branch_blacklist ~w(main master develop)

  defp validate_branch(cs, field \\ :head_branch, msg \\ "") do
    validate_change(cs, field, fn
      ^field, b when b in @branch_blacklist ->
        [{field, "agent runs are forbidden on reserved branches #{Enum.join(@branch_blacklist, ", ")}#{msg}"}]
      ^field, _ -> []
    end)
  end
end
