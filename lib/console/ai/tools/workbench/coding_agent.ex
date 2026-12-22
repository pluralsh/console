defmodule Console.AI.Tools.Workbench.CodingAgent do
  use Console.AI.Tools.Workbench.Base
  import Console.Deployments.Pr.Git, only: [to_http: 2]
  alias Console.AI.Tool
  alias Console.Schema.{User, AIUsage, AgentRuntime, AgentRun, Workbench, WorkbenchJob, WorkbenchJobActivity}
  alias Console.Deployments.{Agents, Workbenches}
  alias Console.{PseudoFS, Repo}

  embedded_schema do
    field :activity,        :map, virtual: true
    field :created_activity, :boolean, virtual: true, default: false
    field :workbench,       :map, virtual: true
    field :job,             :map, virtual: true
    field :skills,          :map, virtual: true
    field :mode,            AgentRun.Mode
    field :babysit,         :boolean
    field :approval,        :boolean
    field :run_id,          Ecto.UUID
    field :pr_url,          :string
    field :repository,      :string
    field :base_branch,     :string
    field :prompt,          :string
    field :attachments,     {:array, :string}
  end

  @valid ~w(mode repository base_branch prompt babysit approval run_id pr_url attachments)a

  def changeset(%__MODULE__{workbench: bench, job: job} = model, attrs) do
    model
    |> cast(attrs, @valid)
    |> validate_required([:prompt])
    |> validate_run_args(attrs)
    |> fix_mode(bench, job)
    |> fix_babysit(bench, job)
    |> fix_approval(bench, job)
    |> validate_repository(bench)
    |> validate_attachments()
  end

  defp validate_run_args(cs, attrs) do
    cs = case Enum.any?([:followup, "followup", :head_branch, "head_branch"], &Map.has_key?(attrs, &1)) do
      true -> add_error(cs, :run_id, "followup and head_branch are no longer supported. Use run_id to continue a coding run")
      false -> cs
    end

    case {get_field(cs, :mode), get_field(cs, :run_id), get_field(cs, :pr_url)} do
      {:review, id, _} when not is_nil(id) -> add_error(cs, :run_id, "review mode cannot continue a prior run")
      {:review, _, _} -> validate_required(cs, [:repository, :base_branch, :pr_url])
      {_, nil, nil} -> validate_required(cs, [:mode, :repository])
      _ -> cs
    end
  end

  defp validate_attachments(cs) do
    case {get_field(cs, :attachments), PseudoFS.enabled?()} do
      {[_ | _], false} -> add_error(cs, :attachments, "file attachments require the workbench filesystem to be enabled")
      _ -> cs
    end
  end

  defp fix_mode(cs, bench, job) do
    case {get_field(cs, :mode), WorkbenchJob.coding_review?(job)} do
      {:review, false} -> add_error(cs, :mode, "review mode is not enabled for this workbench job")
      _ -> fix_write_mode(cs, bench, job)
    end
  end

  defp fix_write_mode(cs, _, %WorkbenchJob{modes: %WorkbenchJob.Modes{plan: true}}) do
    case get_change(cs, :mode) do
      :write -> add_error(cs, :mode, "write mode is not allowed for workbench jobs that specify planning mode")
      _ -> cs
    end
  end
  defp fix_write_mode(cs, %Workbench{configuration: %{coding: %{mode: :read}}}, _) do
    case get_change(cs, :mode) do
      :write -> add_error(cs, :mode, "write mode is not allowed for workbenches that specify read-only coding agents")
      _ -> cs
    end
  end
  defp fix_write_mode(cs, _, _), do: cs

  defp fix_babysit(cs, _, %WorkbenchJob{modes: %WorkbenchJob.Modes{coding: %{babysit: true}}}),
    do: put_change(cs, :babysit, true)
  defp fix_babysit(cs, %Workbench{configuration: %{coding: %{enable_babysitting: true}}}, _), do: cs
  defp fix_babysit(cs, _, _), do: put_change(cs, :babysit, false)

  defp fix_approval(cs, _, %WorkbenchJob{modes: %WorkbenchJob.Modes{coding: %{approval: true}}}),
    do: put_change(cs, :approval, true)
  defp fix_approval(cs, _, _), do: put_change(cs, :approval, false)

  defp validate_repository(cs, %Workbench{configuration: %{coding: %{repositories: [_ | _] = repos}}}) do
    conn = Tool.agent_runtime() |> Agents.scm_connection()
    repos = Enum.map(repos, &to_http(conn, &1))

    case get_field(cs, :repository) do
      val when is_binary(val) ->
        put_change(cs, :repository, to_http(conn, val))
      _ -> cs
    end
    |> validate_inclusion(
      :repository,
      repos,
      message: "coding agents are restricted to just the [#{Enum.join(repos, ", ")}] repository urls"
    )
  end
  defp validate_repository(cs, _), do: cs

  @json_schema Console.priv_file!("tools/workbench/coding_agent.json") |> Jason.decode!()
  @review_json_schema Console.priv_file!("tools/workbench/coding_agent_review.json") |> Jason.decode!()

  def json_schema(%__MODULE__{job: job}) do
    case WorkbenchJob.coding_review?(job) do
      true -> @review_json_schema
      _ -> @json_schema
    end
    |> maybe_attachments()
  end
  def json_schema(_), do: maybe_attachments(@json_schema)

  defp maybe_attachments(schema) do
    case PseudoFS.enabled?() do
      true -> schema
      false -> update_in(schema, ["properties"], &Map.delete(&1, "attachments"))
    end
  end
  def name(_), do: "workbench_coding_agent"
  def description(%__MODULE__{job: job}) do
    case WorkbenchJob.coding_review?(job) do
      true ->
        "Invokes a coding agent to analyze a repository, make a code change, or review an existing pull request. Review mode is enabled for this job. For pull request review tasks you MUST set mode=review, base_branch to the PR's head branch (the branch containing the changes, not the PR target), and pr_url to the pull request URL. Only use this once you've gathered enough information to craft an effective prompt."
      _ ->
        "Invokes a coding agent to analyze a repository or make a code change. Only use this once you've gathered enough information to craft an effective prompt."
    end
  end
  def description(_), do: "Invokes a coding agent to analyze a repository or make a code change. Only use this once you've gathered enough information to craft an effective prompt."

  @run_attrs ~w(mode repository prompt activity babysit approval attachments)a

  def implement(%__MODULE__{} = args) do
    case Tool.actor() do
      %User{} = user -> run(args, user)
      _ -> {:error, "no actor found for this session"}
    end
  end

  defp run(%{run_id: id} = args, user) when is_binary(id), do: continue(args, user)
  defp run(%{mode: mode, pr_url: url} = args, user) when mode != :review and is_binary(url), do: continue(args, user)
  defp run(args, user) do
    with %AgentRuntime{} = runtime <- Tool.agent_runtime(),
         {:ok, args} <- ensure_activity(args) do
      Agents.create_agent_run(run_args(args), runtime.id, user)
      |> finish_activity(args)
    else
      nil -> {:error, "no runtime found, you need to manually specify this in the chat context menu"}
      err -> err
    end
  end

  @analysis_instruction "Before finishing this turn, you MUST call updateAgentRunAnalysis again with a fresh summary and detailed analysis. The workbench can no longer use the previous analysis."

  defp continue(%{job: %WorkbenchJob{workbench_id: wid}} = args, user) do
    query = AgentRun.for_user(user.id) |> AgentRun.for_workbench(wid)
    prompt = "#{args.prompt}\n\n#{@analysis_instruction}"

    with %AgentRun{} = prior <- prior_run(query, args),
         {:ok, run} <- Agents.create_prompt(prompt, prior.id, user, [], args.attachments || [], &associate_activity(args, &1), args.babysit) do
      {:ok, %{run | tool: args.id}}
    else
      nil -> {:error, "no matching prior run owned by this user on this workbench. Start a new coding run"}
      {:error, reason} when is_binary(reason) -> {:error, "#{reason}. Start a new coding run if this session cannot continue."}
      err -> err
    end
  end
  defp continue(_, _), do: {:error, "a workbench job is required to continue a coding run"}

  defp prior_run(query, %{run_id: id}) when is_binary(id), do: Repo.get(query, id)
  defp prior_run(query, %{pr_url: url}),
    do: query |> AgentRun.for_pr_url(url) |> AgentRun.ordered(desc: :inserted_at, desc: :id) |> AgentRun.with_limit(1) |> Repo.one()

  defp associate_activity(args, run) do
    metadata = %{
      starting_usage: run.usage && AIUsage.to_map(run.usage),
      live_followup: run.status in [:running, :babysitting]
    }

    with :ok <- validate_prior(run, args),
         {:ok, activity} <- create_activity(args, metadata),
      do: Workbenches.associate_agent_run(activity, run.id)
  end

  defp validate_prior(%{approval: false}, %{approval: true}), do: {:error, "this job requires approval"}
  defp validate_prior(%{mode: mode}, %{mode: requested}) when not is_nil(requested) and mode != requested,
    do: {:error, "a continuation must use the prior run's mode"}
  defp validate_prior(run, args) do
    # Apply the current job's restrictions to the actual session even if the caller omits its mode and repository.
    cs = change(%{args | mode: nil, repository: nil}, %{mode: run.mode, repository: run.repository})
         |> fix_mode(args.workbench, args.job)
         |> validate_repository(args.workbench)
    with {:ok, prior} <- apply_action(cs, :validate) do
      case args.repository do
        repo when repo in [nil, prior.repository, run.repository] -> :ok
        _ -> {:error, "a continuation must use the prior run's repository"}
      end
    end
  end

  # runs spawned by the engine get their own activity, which must exist before the run so the run is
  # linked to the workbench job (attachments and pr bookkeeping resolve the job through it)
  defp ensure_activity(%__MODULE__{activity: %WorkbenchJobActivity{}} = args), do: {:ok, args}
  defp ensure_activity(%__MODULE__{job: %WorkbenchJob{id: id}} = args) when is_binary(id) do
    with {:ok, activity} <- create_activity(args), do: {:ok, %{args | activity: activity, created_activity: true}}
  end
  defp ensure_activity(args), do: {:ok, args}

  defp create_activity(%{job: job, prompt: prompt, id: tool}, metadata \\ %{}) do
    call = Map.merge(tool_call(tool), metadata)
    Workbenches.create_job_activity(%{type: :coding, status: :pending, prompt: prompt, tool_call: call}, job)
  end

  # Association happens inside the run transaction. Reload and publish the committed activity,
  # and give the engine the exact activity to await for this tool call.
  defp finish_activity({:ok, run}, %{activity: %WorkbenchJobActivity{id: id}} = args) do
    activity = Workbenches.get_workbench_job_activity(id)
    if args.created_activity, do: Workbenches.notify({:ok, activity}, :update)
    {:ok, %{run | tool: args.id, activity: activity}}
  end
  defp finish_activity({:ok, run}, args), do: {:ok, %{run | tool: args.id}}
  defp finish_activity(err, args), do: fail_activity(args, err)

  defp fail_activity(%__MODULE__{activity: %WorkbenchJobActivity{} = activity, created_activity: true}, err) do
    Workbenches.update_job_activity(%{status: :failed, result: %{error: "failed to create agent run: #{format_error(err)}"}}, activity)
    err
  end
  defp fail_activity(_, err), do: err

  defp tool_call(%Tool{id: id, name: name, arguments: args}) when is_binary(id),
    do: %{call_id: id, name: name, arguments: args}
  defp tool_call(_), do: %{name: name(nil)}

  defp format_error({:error, %Ecto.Changeset{} = cs}),
    do: Enum.join(Console.GraphQl.Helpers.resolve_changeset(cs), ", ")
  defp format_error({:error, msg}) when is_binary(msg), do: msg
  defp format_error(err), do: inspect(err)

  defp run_args(%{mode: :review} = tool), do: Map.put(base_args(tool), :followup_pr_url, tool.pr_url)
  defp run_args(tool), do: base_args(tool)

  defp base_args(tool) do
    Map.take(tool, @run_attrs)
    |> Map.put(:skills, skills(tool.skills))
    |> Map.put(:branch, tool.base_branch)
  end

  @skill_attrs ~w(name description contents)a

  defp skills(%{} = skills), do: skills(Map.values(skills))
  defp skills([_ | _] = skills) do
    Enum.map(skills, fn
      %{} = skill -> Map.take(skill, @skill_attrs)
      _ -> nil
    end)
    |> Enum.reject(&is_nil/1)
  end
  defp skills(_), do: []
end
