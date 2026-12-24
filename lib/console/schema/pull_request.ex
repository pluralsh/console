defmodule Console.Schema.PullRequest do
  use Console.Schema.Base
  alias Console.Schema.{
    Cluster,
    Service,
    PolicyBinding,
    Stack,
    Flow,
    PrGovernance,
    AgentSession,
    AgentRun,
    User,
    WorkbenchJob,
    Workbench,
    StackRun,
    Devbox,
    DevboxInstance,
    DevboxInstanceSession
  }

  defmodule Aggregate do
    defstruct [:merged, :merge_rate, :hours_saved]
  end

  defenum Status, open: 0, merged: 1, closed: 2
  defenum ChangeType, gitops: 0, application: 1, configuration: 2
  defenum Source, mcp: 0, egress: 1, devbox: 2

  schema "pull_requests" do
    field :url,                :string
    field :status,             Status, default: :open
    field :title,              :string
    field :body,               :string
    field :creator,            :string
    field :labels,             {:array, :string}
    field :ref,                :string
    field :base,               :string
    field :sha,                :string
    field :polled_sha,         :string
    field :commit_sha,         :string
    field :approver,           :string
    field :preview,            :string
    field :review_comment_id,  :string
    field :attributes,         :map
    field :patch,              :binary
    field :agent_id,           :string
    field :approved,           :boolean, default: false
    field :governance_state,   :map
    field :governance_poll_at, :utc_datetime_usec
    field :next_poll_at,       :utc_datetime_usec
    field :merge_cron,         :string
    field :merge_attempt_at,   :utc_datetime_usec
    field :source,             Source
    field :metadata,           :map

    field :notifications_policy_id, :binary_id

    field :comment_id,         :string,  virtual: true
    field :fresh,              :boolean, virtual: true, default: false
    field :governance_changed, :boolean, virtual: true, default: false
    field :merge_cron_changed, :boolean, virtual: true, default: false

    embeds_one :difficulty, Difficulty, on_replace: :update do
      field :type,  Console.Schema.PullRequest.ChangeType
      field :lines, :integer
    end

    belongs_to :cluster,        Cluster
    belongs_to :service,        Service
    belongs_to :stack,          Stack
    belongs_to :flow,           Flow
    belongs_to :governance,     PrGovernance
    belongs_to :session,        AgentSession
    belongs_to :agent_run,      AgentRun
    belongs_to :author,         User
    belongs_to :workbench_job,  WorkbenchJob
    belongs_to :workbench,      Workbench
    belongs_to :stack_run,      StackRun
    belongs_to :devbox,         Devbox
    belongs_to :devbox_instance, DevboxInstance
    belongs_to :devbox_instance_session, DevboxInstanceSession

    has_many :notifications_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :notifications_policy_id

    timestamps()
  end

  def for_status(query \\ __MODULE__, status) do
    from(pr in query, where: pr.status == ^status)
  end

  def for_statuses(query \\ __MODULE__, statuses) do
    from(pr in query, where: pr.status in ^statuses)
  end

  def pollable(query \\ __MODULE__) do
    now = DateTime.utc_now()
    stale = Timex.shift(now, days: -7)
    from(pr in query,
      where: (is_nil(pr.next_poll_at) or pr.next_poll_at < ^now) and
             coalesce(pr.updated_at, pr.inserted_at) >= ^stale,
      order_by: [asc: :next_poll_at])
  end

  def mergeable(query \\ __MODULE__) do
    now = DateTime.utc_now()
    from(pr in query,
      where: not is_nil(pr.merge_attempt_at) and pr.merge_attempt_at <= ^now and pr.status == ^:open,
      order_by: [asc: :merge_attempt_at]
    )
  end

  def icon(%__MODULE__{status: :merged}), do: "✔"
  def icon(%__MODULE__{status: :closed}), do: "❌"
  def icon(_), do: ""

  def open(query \\ __MODULE__) do
    from(pr in query, where: pr.status == ^:open)
  end

  def search(query \\ __MODULE__, q) do
    from(pr in query, where: ilike(pr.title, ^"%#{q}%"))
  end

  def for_cluster(query \\ __MODULE__, cid) do
    from(pr in query, where: pr.cluster_id == ^cid)
  end

  def for_service(query \\ __MODULE__, sid) do
    from(pr in query, where: pr.service_id == ^sid)
  end

  def for_stack(query \\ __MODULE__, stack_id) do
    from(pr in query, where: pr.stack_id == ^stack_id)
  end

  def for_stack_run(query \\ __MODULE__, stack_run_id) do
    from(pr in query, where: pr.stack_run_id == ^stack_run_id, limit: 1)
  end

  def for_flow(query \\ __MODULE__, flow_id) do
    from(pr in query, where: pr.flow_id == ^flow_id)
  end

  def for_agent(query \\ __MODULE__, agent_id) do
    from(pr in query, where: pr.agent_id == ^agent_id)
  end

  def for_agent_run(query \\ __MODULE__, run_id) do
    from(pr in query, where: pr.agent_run_id == ^run_id)
  end

  def for_author(query \\ __MODULE__, author_id) do
    from(pr in query, where: pr.author_id == ^author_id)
  end

  def for_devbox(query \\ __MODULE__, devbox_id) do
    from(pr in query, where: pr.devbox_id == ^devbox_id)
  end

  def for_devbox_instance(query \\ __MODULE__, instance_id) do
    from(pr in query, where: pr.devbox_instance_id == ^instance_id)
  end

  def for_devbox_thread(query \\ __MODULE__, session_id) do
    from(pr in query, where: pr.devbox_instance_session_id == ^session_id)
  end

  def with_workbench(query \\ __MODULE__) do
    from(pr in query, where: not is_nil(pr.workbench_id))
  end

  def for_workbench_job(query \\ __MODULE__, workbench_job_id) do
    from(pr in query, where: pr.workbench_job_id == ^workbench_job_id)
  end

  def pending_governance(query \\ __MODULE__) do
    from(pr in query, where:
      not is_nil(pr.governance_id) and not pr.approved and pr.status == ^:open and
      (is_nil(pr.governance_poll_at) or pr.governance_poll_at < ^DateTime.utc_now())
    )
  end

  def stack(query \\ __MODULE__) do
    from(pr in query, where: not is_nil(pr.stack_id))
  end

  def ordered(query \\ __MODULE__, order \\ [desc: :inserted_at]) do
    from(pr in query, order_by: ^order)
  end

  def stream(query \\ __MODULE__), do: ordered(query, asc: :id)

  def workbench_merge_rates(query \\ Workbench, period) do
    from(w in query,
      join: r in subquery(avg_workbench_merge_rates(query, period)),
      on: w.id == r.workbench_id,
      select: %{
        workbench: w,
        timestamp: r.timestamp,
        merge_rate: r.merge_rate
      },
      order_by: [desc: r.timestamp]
    )
  end

  defp avg_workbench_merge_rates(query, period) do
    period = normalize_period(period)
    {lookback_value, lookback_unit} = lookback_window(period)

    from(pr in __MODULE__,
      join: w in subquery(query),
        on: w.id == pr.workbench_id,
      where: pr.inserted_at >= ago(^lookback_value, ^lookback_unit),
      group_by: [w.id, 2],
      select: %{
        workbench_id: w.id,
        timestamp: fragment("date_trunc(?, ?) at time zone 'UTC'", ^period, pr.inserted_at),
        merge_rate:
          fragment(
            "?::float",
            avg(fragment("case when ? = 1 then 1.0 else 0.0 end", pr.status))
          )
      },
      order_by: [desc: 2]
    )
  end

  def workbench_job_ids(query \\ __MODULE__) do
    from(pr in query, select: pr.workbench_job_id)
  end

  def for_workbench_jobs(query \\ __MODULE__) do
    from(pr in query, where: not is_nil(pr.workbench_job_id))
  end

  # keyed on workbench_id rather than the job, as jobs are pruned and nilify workbench_job_id
  def for_workbenches(query \\ __MODULE__, workbench_query) do
    from(pr in query, where: pr.workbench_id in subquery(Workbench.ids(workbench_query)))
  end

  # Hand-authoring rates (changed lines per engineer hour) used to estimate the
  # time a merged PR saved. Lines are capped so generated or vendored changes
  # don't dominate, and every PR costs at least @min_pr_hours of context and review.
  @lines_per_hour %{gitops: 150.0, configuration: 100.0, application: 50.0}
  @max_pr_lines 2_000
  @min_pr_hours 0.25

  def aggregates(query \\ __MODULE__) do
    from(pr in query,
      select: %Aggregate{
        merged: sum(fragment("case when ? = 1 then 1 else 0 end", pr.status)),
        merge_rate: fragment("?::float", avg(fragment("case when ? = 1 then 1.0 else 0.0 end", pr.status))),
        hours_saved: fragment(
          """
          coalesce(sum(case when ? = 1 and ? is not null then greatest(
            ?::float,
            least(coalesce((?->>'lines')::integer, 0), ?)::float / case ?->>'type'
              when '0' then ?::float when 'gitops' then ?::float
              when '2' then ?::float when 'configuration' then ?::float
              else ?::float
            end
          ) else 0 end), 0)
          """,
          pr.status,
          pr.difficulty,
          ^@min_pr_hours,
          pr.difficulty,
          ^@max_pr_lines,
          pr.difficulty,
          ^@lines_per_hour.gitops,
          ^@lines_per_hour.gitops,
          ^@lines_per_hour.configuration,
          ^@lines_per_hour.configuration,
          ^@lines_per_hour.application
        )
      }
    )
  end

  def merge_rates(query \\ __MODULE__, period) do
    period = normalize_period(period)
    {lookback_value, lookback_unit} = lookback_window(period)

    from(pr in query,
      where: not is_nil(pr.workbench_id),
      where: pr.inserted_at >= ago(^lookback_value, ^lookback_unit),
      group_by: 1,
      select: %{
        timestamp: fragment("date_trunc(?, ?) at time zone 'UTC'", ^period, pr.inserted_at),
        merge_rate:
          fragment(
            "?::float",
            avg(fragment("case when ? = 1 then 1.0 else 0.0 end", pr.status))
          )
      },
      order_by: [asc: 1]
    )
  end

  @valid ~w(
    url
    ref
    base
    sha
    commit_sha
    approver
    status
    title
    body
    cluster_id
    stack_id
    service_id
    flow_id
    author_id
    creator
    labels
    preview
    review_comment_id
    patch
    agent_id
    governance_id
    approved
    governance_state
    next_poll_at
    session_id
    agent_run_id
    merge_cron
    merge_attempt_at
    workbench_job_id
    workbench_id
    stack_run_id
    devbox_id
    devbox_instance_id
    devbox_instance_session_id
    source
    metadata
  )a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> truncate_fields([:title], 510)
    |> validate_length(:title, max: 255)
    |> validate_length(:url, max: 255)
    |> cast_assoc(:notifications_bindings)
    |> cast_embed(:difficulty, with: &difficulty_changeset/2)
    |> foreign_key_constraint(:cluster_id)
    |> foreign_key_constraint(:service_id)
    |> foreign_key_constraint(:stack_id)
    |> foreign_key_constraint(:flow_id)
    |> put_new_change(:notifications_policy_id, &Ecto.UUID.generate/0)
    |> unique_constraint(:url)
    |> change_markers(governance_id: :governance_changed, merge_cron: :merge_cron_changed)
    |> next_merge_attempt()
    |> validate_required(~w(url title)a)
  end

  defp difficulty_changeset(model, attrs) do
    model
    |> cast(attrs, [:type, :lines])
    |> validate_required([:type, :lines])
  end

  def next_poll_changeset(model, interval) do
    duration = poll_duration(interval)
    jittered = Duration.add(duration, Duration.new!(second: jitter(duration)))

    Ecto.Changeset.change(model, %{
      next_poll_at: DateTime.shift(DateTime.utc_now(), jittered)
    })
  end

  def governance_poll_changeset(model) do
    duration = Duration.new!(minute: 15)
    jittered = Duration.add(duration, Duration.new!(second: jitter(duration)))

    Ecto.Changeset.change(model, %{governance_poll_at: DateTime.shift(DateTime.utc_now(), jittered)})
  end

  def poll_duration(interval) when is_binary(interval) do
    case parse_duration(interval) do
      {:ok, duration} -> duration
      {:error, _} -> poll_duration(nil)
    end
  end
  def poll_duration(_), do: Duration.new!(minute: 5)

  def next_merge_attempt(cs) do
    get_next_attempt(get_change(cs, :merge_cron), nil)
    |> add_cron_changes(cs)
  end

  # schedule from now rather than the last attempt, so a long-overdue pr doesn't walk through every missed cron tick
  # one poll at a time
  def next_merge_attempt(cs, cron) when is_binary(cron) do
    get_next_attempt(cron, nil)
    |> add_cron_changes(cs)
  end

  defp get_next_attempt(nil, _), do: {:ok, %{}}
  defp get_next_attempt(crontab, last_run) when is_binary(crontab) do
    with {:ok, cron} <- Crontab.CronExpression.Parser.parse(crontab),
         {:ok, ts} <- Crontab.Scheduler.get_next_run_date(cron, Timex.to_naive_datetime(last_run || Timex.now())),
      do: {:ok, %{merge_attempt_at: convert_naive(ts)}}
  end

  defp add_cron_changes({:ok, changes}, cs),
    do: Enum.reduce(changes, cs, fn {k, v}, cs -> put_change(cs, k, v) end)
  defp add_cron_changes({:error, err}, cs),
    do: add_error(cs, :merge_cron, "Failed to generate next run date: #{inspect(err)}")

  defp convert_naive(ndt) do
    DateTime.from_naive!(ndt, "Etc/UTC")
    |> Map.put(:microsecond, {0, 6})
  end
end
