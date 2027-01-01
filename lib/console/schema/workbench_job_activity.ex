defmodule Console.Schema.WorkbenchJobActivity do
  use Console.Schema.Base
  alias Console.Schema.{User, WorkbenchJob, WorkbenchJobThought, AgentRun, WorkbenchJobResult, WorkbenchJobActivityAgentRun}

  defenum Status, pending: 0, running: 1, successful: 2, failed: 3, cancelled: 4, needs_approval: 5, rejected: 6
  defenum Type,
    coding: 0,
    observability: 1,
    integration: 2,
    ticketing: 3,
    infrastructure: 4,
    memo: 5,
    plan: 6,
    user: 7,
    memory: 8,
    conclusion: 9,
    canvas: 10,
    skill: 11,
    history: 12,
    search: 13,
    function: 14,
    kubernetes: 15,
    verify: 16,
    exec: 17,
    monitoring: 18,
    self_service: 19

  defguard is_action(type) when type in [:function, :kubernetes, :exec, :monitoring]

  schema "workbench_job_activities" do
    field :status, Status, default: :pending
    field :type,   Type
    field :prompt, :binary

    embeds_one :tool_call, ToolCall, on_replace: :update do
      field :call_id,   :string
      field :name,      :string
      field :arguments, :map
      field :live_followup, :boolean, default: false
      # Run usage is cumulative. Keep the baseline with the call so an engine restart can still account for this turn.
      embeds_one :starting_usage, Console.Schema.AIUsage, on_replace: :update
    end

    embeds_one :result, WorkbenchJobResult, on_replace: :update, primary_key: false do
      field :output,          :string
      field :error,           :string
      field :explanation,     :string
      field :auto_approve,    :boolean
      field :approval_reason, :string

      embeds_one :function_call, FunctionCall, on_replace: :update do
        field :name,    :string
        field :input,   :map
        field :tool_id, :binary_id
      end

      embeds_one :kube_request, Console.AI.Tools.Workbench.KubeRequest, on_replace: :update
      embeds_one :kube_drain,   Console.AI.Tools.Workbench.KubeDrain, on_replace: :update
      embeds_one :kube_exec,    Console.AI.Tools.Workbench.KubeShell, on_replace: :update
      embeds_many :canvas,      Console.Schema.WorkbenchJobResult.CanvasBlock, on_replace: :delete

      embeds_one :job_update, JobUpdate, on_replace: :update do
        field :diff,            :string
        field :objective,       :string
        field :working_theory,  :string
        field :criticism,       :string
        field :conclusion,      :string
        field :topology,        :string

        embeds_many :todos, Console.Schema.WorkbenchJobResult.Todo, on_replace: :delete
      end

      embeds_many :metrics, Metric, on_replace: :delete do
        field :timestamp, :utc_datetime_usec
        field :name,      :string
        field :value,     :float
        field :labels,    :map
      end

      embeds_many :logs, Log, on_replace: :delete do
        field :timestamp, :utc_datetime_usec
        field :message,   :string
        field :labels,    :map
      end

      embeds_many :traces, Trace, on_replace: :delete do
        field :trace_id,  :string
        field :span_id,   :string
        field :parent_id, :string
        field :name,      :string
        field :service,   :string
        field :start,     :utc_datetime_usec
        field :end,       :utc_datetime_usec
        field :tags,      :map
      end

      embeds_many :metrics_queries, Console.Schema.WorkbenchJobResult.ToolQuery, on_replace: :delete
      embeds_many :logs_queries, Console.Schema.WorkbenchJobResult.ToolQuery, on_replace: :delete
      embeds_many :traces_queries, Console.Schema.WorkbenchJobResult.ToolQuery, on_replace: :delete

      embeds_one :metrics_query, Console.Schema.WorkbenchJobResult.ToolQuery, on_replace: :update
      embeds_one :logs_query, Console.Schema.WorkbenchJobResult.ToolQuery, on_replace: :update
      embeds_one :traces_query, Console.Schema.WorkbenchJobResult.ToolQuery, on_replace: :update
    end

    belongs_to :workbench_job, WorkbenchJob
    belongs_to :agent_run,     AgentRun
    belongs_to :user,          User

    has_many :agent_run_associations, WorkbenchJobActivityAgentRun,
      on_replace: :delete,
      foreign_key: :workbench_job_activity_id
    has_many :agent_runs, through: [:agent_run_associations, :agent_run]
    has_many :attachments, Console.Schema.Attachment

    has_many :thoughts, WorkbenchJobThought,
      on_replace: :delete,
      foreign_key: :activity_id

    timestamps()
  end

  def for_workbench_job(query \\ __MODULE__, job_id) do
    from(a in query, where: a.workbench_job_id == ^job_id)
  end

  def for_agent_run(query \\ __MODULE__, agent_run_id) do
    from(a in query, where: a.agent_run_id == ^agent_run_id)
  end

  def live_followups(query \\ __MODULE__) do
    from(a in query, where: a.tool_call["live_followup"] == true)
  end

  def for_status(query \\ __MODULE__, status) do
    from(a in query, where: a.status == ^status)
  end

  def for_type(query \\ __MODULE__, type) do
    from(a in query, where: a.type == ^type)
  end

  def for_user(query \\ __MODULE__, %User{} = user) do
    from(a in query,
      join: j in subquery(WorkbenchJob.for_user(user)),
      on: j.id == a.workbench_job_id
    )
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :inserted_at]) do
    from(a in query, order_by: ^order)
  end

  @valid ~w(status type prompt workbench_job_id agent_run_id user_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> sanitize_text([:prompt])
    |> cast_embed(:result, with: &result_changeset/2)
    |> cast_embed(:tool_call, with: &activity_tool_call_changeset/2)
    |> foreign_key_constraint(:workbench_job_id)
    |> foreign_key_constraint(:agent_run_id)
    |> foreign_key_constraint(:user_id)
    |> validate_required([:status, :type, :prompt, :workbench_job_id])
  end

  defp activity_tool_call_changeset(model, attrs) do
    model
    |> tool_call_changeset(attrs)
    |> cast(attrs, [:live_followup])
    |> cast_embed(:starting_usage)
  end

  def tool_call_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(call_id name arguments)a)
    |> sanitize_text([:call_id, :name, :arguments])
  end

  defp result_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(output error explanation auto_approve approval_reason)a)
    |> sanitize_text([:output, :error, :explanation, :approval_reason])
    |> cast_embed(:function_call, with: &function_call_changeset/2)
    |> cast_embed(:job_update, with: &job_update_changeset/2)
    |> cast_embed(:metrics, with: &metric_changeset/2)
    |> cast_embed(:logs, with: &log_changeset/2)
    |> cast_embed(:traces, with: &trace_changeset/2)
    |> cast_embed(:metrics_query)
    |> cast_embed(:logs_query)
    |> cast_embed(:traces_query)
    |> cast_embed(:metrics_queries)
    |> cast_embed(:logs_queries)
    |> cast_embed(:traces_queries)
    |> cast_embed(:canvas)
    |> cast_embed(:kube_request)
    |> cast_embed(:kube_drain)
    |> cast_embed(:kube_exec)
  end

  defp function_call_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(name input tool_id)a)
    |> sanitize_text([:name, :input])
    |> validate_required([:name, :input, :tool_id])
  end

  defp job_update_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(diff objective working_theory criticism conclusion topology)a)
    |> sanitize_text(~w(diff objective working_theory criticism conclusion topology)a)
    |> cast_embed(:todos, with: &WorkbenchJobResult.todo_changeset/2)
  end

  def metric_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(timestamp name value labels)a)
    |> sanitize_text([:name, :labels])
  end

  def log_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(timestamp message labels)a)
    |> sanitize_text([:message, :labels])
  end

  def trace_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(trace_id span_id parent_id name service start end tags)a)
    |> sanitize_text(~w(trace_id span_id parent_id name service tags)a)
  end
end
