defmodule Console.Devboxes.AgentRuns do
  @moduledoc """
  Binds a workbench coding run to its own devbox instance, root thread and prompt IDs.
  Gateway calls always happen after their identifying rows commit so ingest can see them,
  and a replacement harness can safely repeat an unacknowledged call.
  """
  use Console.Services.Base
  import Console.Deployments.Policies, only: [allow: 3]
  alias Console.Devboxes
  alias Console.Devboxes.{Control, Error, Threads}
  alias Console.AI.Workbench.Filesystem
  alias Console.Deployments.Pr.{Git, Target}
  alias Console.Deployments.{Agents, Clusters, Workbenches}
  alias Console.Federation.Workload
  alias Console.Schema.{
    AgentPrompt, AgentRun, AgentRuntime, Cluster, Devbox, DevboxAgentRunTurn, DevboxInstance,
    DevboxInstanceSession, DevboxSnapshot, User, WorkbenchJob, WorkbenchJobActivity
  }

  def resolve_runtime(attrs, runtime, cid) do
    case attrs[:runner_type] || (runtime && runtime.runner_type) || :kubernetes do
      :kubernetes when not is_nil(attrs.devbox) -> {:error, "a devbox requires runnerType DEVBOX"}
      :kubernetes when not is_nil(attrs.snapshot_id) -> {:error, "a snapshot requires runnerType DEVBOX"}
      :kubernetes -> {:ok, Map.merge(attrs, %{runner_type: :kubernetes, devbox_id: nil, snapshot_id: nil})}
      :devbox -> resolve_devbox(attrs, runtime, cid)
    end
  end

  defp resolve_devbox(%{runner_type: :devbox} = attrs, _, _) when not is_map_key(attrs, :devbox) or is_nil(attrs.devbox),
    do: {:error, "a devbox name is required for a devbox runner"}
  defp resolve_devbox(attrs, runtime, cid) do
    with {:ok, %Devbox{} = box} <- target(attrs[:devbox], runtime, cid),
         false <- (attrs[:type] || (runtime && runtime.type)) == :custom,
         {:ok, snapshot} <- snapshot(attrs, runtime, box) do
      {:ok, Map.merge(attrs, %{runner_type: :devbox, devbox_id: box.id, snapshot_id: snapshot})}
    else
      true -> {:error, "custom agents cannot use a devbox runner"}
      err -> err
    end
  end

  defp target(name, _, cid) when is_binary(name) and byte_size(name) > 0 do
    case Devboxes.get_devbox_by_name(cid, name) do
      %Devbox{} = devbox -> {:ok, devbox}
      _ -> {:error, "devbox #{name} is not registered in the runtime's cluster"}
    end
  end
  defp target(nil, %AgentRuntime{devbox_id: id}, _) when is_binary(id), do: {:ok, Devboxes.get_devbox!(id)}
  defp target(_, _, _), do: {:error, "a devbox name is required for a devbox runner"}

  defp snapshot(attrs, runtime, %Devbox{id: id}) do
    # Operator reconciliation supplies the full runner configuration. Policy-only updates retain it.
    default = case {attrs, runtime} do
      {%{runner_type: _}, _} -> nil
      {_, %AgentRuntime{snapshot_id: saved}} -> saved
      _ -> nil
    end
    lookup_snapshot(Map.get(attrs, :snapshot_id, default), id)
  end

  defp lookup_snapshot(nil, _), do: {:ok, nil}
  defp lookup_snapshot(sid, box_id) do
    with {:ok, id} <- Ecto.UUID.cast(sid),
         %DevboxSnapshot{} <- Repo.get_by(DevboxSnapshot, id: id, devbox_id: box_id) do
      {:ok, id}
    else
      :error -> {:error, "invalid devbox snapshot ID"}
      nil -> {:error, "snapshot does not belong to the runtime's devbox"}
    end
  end

  @doc """
  Records on a devbox-backed run's instance that it's managed by that run, in the run's own transaction.  The id
  outlives the run, so a pruned run's instance stays managed rather than turning ordinary, and an instance never
  moves to another run.
  """
  @spec bind_instance(AgentRun.t) :: {:ok, AgentRun.t} | Console.error
  def bind_instance(%AgentRun{runner_type: :devbox, devbox_instance_id: iid, id: rid} = run) when is_binary(iid) do
    DevboxInstance.claimable(iid, rid)
    |> Repo.update_all(set: [managed_run_id: rid])
    |> case do
      {1, _} -> {:ok, run}
      _ -> {:error, "a managed devbox cannot be rebound to a different run"}
    end
  end
  def bind_instance(%AgentRun{} = run), do: {:ok, run}

  def reserve(%AgentRuntime{runner_type: :kubernetes}, task, _), do: {:ok, nil, task}
  def reserve(%AgentRuntime{runner_type: :devbox} = runtime, %{activity: %WorkbenchJobActivity{workbench_job_id: jid}, repository: repo} = task, user) when is_binary(repo) do
    attrs = %{devbox_id: runtime.devbox_id, snapshot_id: runtime.snapshot_id, agent: runtime.type,
              model: runtime.model, repositories: [repo]}
    with %WorkbenchJob{workbench_id: wid, workbench: wb} <- Repo.preload(Workbenches.get_workbench_job(jid), :workbench),
         :ok <- allowed_repository(wb, repo),
         {:ok, %{instance: inst, devbox: box, snapshot: snapshot}} <- Devboxes.reserve_instance(attrs, wid, user),
         :ok <- snapshot_repository(snapshot, repo),
         %Console.Schema.ScmConnection{} = conn <- Devboxes.Credentials.scm_connection(box, repo) || {:error, "no SCM connection matches the repository HTTPS origin"},
         :ok <- available_agent(Devbox.agent(box, inst.agent)),
         {:ok, task} <- followup_attrs(runtime, conn, task) do
      {:ok, inst.id, task}
    else
      nil -> {:error, "workbench job not found"}
      err -> err
    end
  end
  def reserve(%AgentRuntime{runner_type: :devbox}, _, _), do: {:error, "launch this devbox runtime from a workbench coding activity"}

  defp followup_attrs(runtime, conn, %{followup: true, repository: repo} = task) when not is_map_key(task, :mode) or task.mode == :write do
    # Check the runtime allowlist before requesting PR details from SCM.
    with true <- AgentRuntime.allowed_repository?(runtime, repo) || {:error, "repository is not allowed for this runtime"},
         {:ok, target} <- Target.resolve(conn, repo, task[:followup_pr_url], task[:head_branch], task[:branch]),
      do: {:ok, Map.merge(task, target)}
  end
  defp followup_attrs(_, conn, %{followup_pr_url: url, repository: repo} = task) when not is_nil(url) do
    with :ok <- Target.validate_repository(conn, repo, url), do: {:ok, Map.delete(task, :head_branch)}
  end
  defp followup_attrs(_, _, task), do: {:ok, Map.delete(task, :head_branch)}

  def verify_followup_target(%AgentRun{runner_type: :devbox, mode: :write, followup: true, followup_pr_url: url} = run) when is_binary(url) do
    head = run.head_branch
    with {:ok, %{head_branch: ^head}} <- Target.resolve(Agents.scm_connection(run), run.repository, url, head, run.branch) do
      :ok
    else
      _ -> {:error, "the assigned pull request no longer matches this run"}
    end
  end
  def verify_followup_target(_), do: :ok

  defp snapshot_repository(nil, _), do: :ok
  defp snapshot_repository(%DevboxSnapshot{repository_scope: scope}, repo) when is_binary(scope) do
    case Git.repository_key(scope) == Git.repository_key(repo) do
      true -> :ok
      false -> {:error, "the snapshot is scoped to a different repository"}
    end
  end
  defp snapshot_repository(_, _), do: {:error, "the snapshot has no verified repository scope"}

  defp available_agent(%Devbox.Agent{type: type, probe_status: :missing}), do: {:error, "the devbox is missing the #{type} agent"}
  defp available_agent(%Devbox.Agent{}), do: :ok

  defp allowed_repository(%{configuration: %{coding: %{repositories: [_ | _] = allowed}}}, repo) do
    if Enum.any?(allowed, &(Git.repository_key(&1) == Git.repository_key(repo))),
      do: :ok, else: {:error, "repository is not allowed by the workbench"}
  end
  defp allowed_repository(_, _), do: :ok

  # An idle thread is safe to retain. An uncertain or active delivery must stop the
  # dedicated actor as a late gateway response could otherwise start it after cancellation.
  def stop_instance(%AgentRun{runner_type: :devbox, devbox_instance_id: id} = run, reason) when is_binary(id) do
    active = Repo.one(DevboxAgentRunTurn.active_for_run(run.id))
    case {active, run.devbox_instance_session_id} do
      {nil, thread_id} when is_binary(thread_id) -> {:ok, nil}
      _ ->
        with {:ok, inst} <- end_instance(id, reason) do
          if active, do: DevboxAgentRunTurn.finish(active, "cancelled")
          {:ok, inst}
        end
    end
  end
  def stop_instance(_, _), do: {:ok, nil}

  defp end_instance(id, reason) do
    case Repo.get(DevboxInstance.with_lock(), id) do
      %DevboxInstance{status: status} when status in [:completed, :cancelled, :failed] -> {:ok, nil}
      %DevboxInstance{} = inst -> Devboxes.end_instance(inst, :cancelled, reason)
      nil -> {:ok, nil}
    end
  end

  def resumable(%AgentRun{} = run) do
    case Repo.preload(run, [:devbox_instance, :devbox_instance_session]) do
      %{devbox_instance: %DevboxInstance{status: status}, devbox_instance_session: %DevboxInstanceSession{status: thread}}
        when status in [:running, :suspended, :snapshotting, :provisioning] and thread in [:active, :waiting, :closed] ->
          with :ok <- verify_followup_target(run), do: {:ok, run}
      _ -> {:error, "the bound devbox or thread has ended; start a new agent run"}
    end
  end

  def turn(id, key, prompt, %Cluster{} = cluster) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         true <- Workload.bound?(cluster, id),
         {:ok, %{run: run, turn: turn}} <- reserve_turn(id, key, prompt, cluster),
         {:ok, state} <- reconcile(run, turn) do
      case {turn.key, state} do
        {^key, _} -> {:ok, state}
        {_, %{state: "failed", error: error}} -> {:ok, %{state: "failed", error: "previous turn failed: #{error}"}}
        _ -> {:ok, %{state: "pending"}}
      end
    else
      :error -> {:error, "invalid agent run ID"}
      false -> {:error, "token scopes not satisfied"}
      err -> err
    end
  end

  defp reserve_turn(id, key, prompt, %Cluster{id: cid}) do
    start_transaction()
    |> add_operation(:run, fn _ ->
      case Repo.get(AgentRun.with_lock(), id) |> Repo.preload([:runtime, :user, :devbox_instance_session, devbox_instance: :devbox]) do
        %AgentRun{runner_type: :devbox, runtime: %{cluster_id: ^cid}} = run ->
          with :ok <- Clusters.agents_allowed(cid), :ok <- validate_binding(run, cid), do: {:ok, run}
        _ -> {:error, "this cluster does not own the devbox-backed run"}
      end
    end)
    |> add_operation(:turn, fn %{run: run} ->
      requested = Repo.get_by(DevboxAgentRunTurn, agent_run_id: run.id, key: key)
      case {requested, Repo.one(DevboxAgentRunTurn.active_for_run(run.id))} do
        # A replacement harness starts by replaying initial. Recover a different in-flight key
        # first, even if the SCM state that first caused that turn is no longer observable.
        {_, %DevboxAgentRunTurn{} = active} -> {:ok, active}
        {%DevboxAgentRunTurn{} = turn, _} -> {:ok, turn}
        _ when run.status in [:failed, :cancelled, :successful] -> {:error, "agent run has ended"}
        _ -> DevboxAgentRunTurn.changeset(%DevboxAgentRunTurn{}, %{agent_run_id: run.id, key: key, prompt: prompt}) |> Repo.insert()
      end
    end)
    |> execute()
  end

  defp validate_binding(%{devbox_instance: nil}, _), do: :ok
  defp validate_binding(%{user_id: uid, devbox_instance: %{id: iid, user_id: uid, devbox: %{cluster_id: cid}}, devbox_instance_session: thread}, cid) do
    case thread do
      nil -> :ok
      %{instance_id: ^iid} -> :ok
      _ -> {:error, "invalid devbox thread binding"}
    end
  end
  defp validate_binding(_, _), do: {:error, "invalid devbox instance binding"}

  defp reconcile(_, %{state: state} = turn) when state in ["successful", "failed", "cancelled"], do: {:ok, turn}
  defp reconcile(%AgentRun{status: :cancelled}, turn), do: {:ok, DevboxAgentRunTurn.finish(turn, "cancelled")}
  defp reconcile(%AgentRun{status: status}, turn) when status in [:successful, :failed], do: fail(turn, "agent run has ended")
  defp reconcile(%{devbox_instance: nil}, turn), do: fail(turn, "the devbox instance no longer exists")
  defp reconcile(%{devbox_instance: %{status: status, status_reason: reason}}, turn) when status in [:completed, :failed, :cancelled],
    do: fail(turn, reason || "the devbox instance has ended")
  defp reconcile(%{devbox_instance: %{status: :pending} = inst} = run, turn) do
    %{devbox: devbox, workbench: wb, snapshot: snapshot} = inst = Repo.preload(inst, [:devbox, :workbench, :snapshot])
    with {:ok, _} <- allow(wb, run.user, :read),
         {:ok, _} <- allow(devbox, run.user, :create) do
      Control.create_instance(inst, %{devbox: devbox, snapshot: snapshot, idle_policy: Devboxes.idle_policy(devbox, wb), agent_run: run})
      |> Error.control_ok()
      |> result(turn, false)
    else
      err -> result(err, turn, false)
    end
  end
  defp reconcile(%{devbox_instance: %{status: status}}, turn) when status in [:provisioning, :snapshotting], do: {:ok, turn}
  defp reconcile(%{devbox_instance_session: %{status: :deleted}}, turn), do: fail(turn, "the bound devbox thread was deleted")
  defp reconcile(%{devbox_instance_session: %{acp_session_id: nil, error: %{} = err}}, turn),
    do: fail(turn, err[:message] || err["message"] || "the devbox thread failed to start")
  defp reconcile(_, %{state: "running"} = turn), do: {:ok, turn}
  defp reconcile(%{devbox_instance: inst, user: user} = run, turn) do
    with {:ok, _} <- allow(inst, user, :read),
         {:ok, thread} <- ensure_thread(run, inst, user),
         {:ok, thread} <- resume(thread, user),
         {:ok, atts} <- prompt_attachments(run, turn.key),
         {:ok, res} <- deliver(inst, thread, turn, atts, user) do
      result({:ok, res}, turn, true)
    else
      err -> result(err, turn, true)
    end
  end

  defp fail(turn, reason), do: {:ok, DevboxAgentRunTurn.finish(turn, "failed", reason)}

  defp result({:ok, _}, turn, true), do: {:ok, DevboxAgentRunTurn.mark_running(turn)}
  defp result({:ok, _}, turn, false), do: {:ok, turn}
  defp result({:error, %{extensions: %{code: code}}}, turn, _) when code in ["TIMEOUT", "CLUSTER_OFFLINE", "CONNECTION_INTERRUPTED", "INSTANCE_STARTING", "INSTANCE_SUSPENDED"],
    do: {:ok, turn}
  defp result({:error, %{message: msg}}, turn, _), do: fail(turn, msg)
  defp result({:error, msg}, turn, _) when is_binary(msg), do: fail(turn, msg)
  defp result(err, _, _), do: err

  defp ensure_thread(%{devbox_instance_session: %DevboxInstanceSession{} = t}, _, _), do: {:ok, t}
  defp ensure_thread(run, inst, user) do
    with {:ok, cwd} <- Threads.run_checkout(inst, run), do: reserve_thread(run, inst, cwd, user)
  end

  defp reserve_thread(run, inst, cwd, user) do
    start_transaction()
    |> add_operation(:run, fn _ -> {:ok, Repo.get!(AgentRun.with_lock(), run.id)} end)
    |> add_operation(:thread, fn
      %{run: %{status: status}} when status in [:cancelled, :failed, :successful] -> {:error, "agent run has ended"}
      %{run: %{devbox_instance_session_id: id}} when is_binary(id) -> {:ok, Threads.get_thread!(id)}
      %{run: locked} ->
        attrs = %{agent: inst.agent, model: inst.requested_model, cwd: cwd,
                  title: Threads.run_title(run.prompt)}
        with {:ok, %{thread: t}} <- Threads.reserve_thread(attrs, inst.id, user),
             {:ok, _} <- Ecto.Changeset.change(locked, devbox_instance_session_id: t.id) |> Repo.update(),
          do: {:ok, t}
    end)
    |> execute(extract: :thread)
  end

  defp resume(%{status: :closed, id: id}, user), do: Threads.resume_thread(id, user)
  defp resume(thread, _), do: {:ok, thread}

  defp prompt_attachments(run, "initial"), do: {:ok, Repo.preload(run, :attachments).attachments}
  defp prompt_attachments(run, "user:" <> seq) do
    with {seq, ""} when seq > 0 and seq <= 9_223_372_036_854_775_807 <- Integer.parse(seq),
         %AgentPrompt{} = prompt <- Repo.get_by(AgentPrompt, agent_run_id: run.id, seq: seq) do
      {:ok, Repo.preload(prompt, :attachments).attachments}
    else
      _ -> {:error, "queued prompt does not belong to this agent run"}
    end
  end
  defp prompt_attachments(_, _), do: {:ok, []}

  defp deliver(inst, thread, turn, attachments, user) do
    if Enum.all?(attachments, &(&1.workbench_id == inst.workbench_id)) do
      {uploads, linked} = Enum.split_with(attachments, &String.starts_with?(&1.path, Filesystem.uploads() <> "/"))
      prompt = with_file_paths(turn.prompt, linked)
      dispatch(inst, thread, turn.id, prompt, uploads, user)
    else
      {:error, "attachment does not belong to the run's workbench"}
    end
  end

  defp with_file_paths(prompt, []), do: prompt
  defp with_file_paths(prompt, linked) do
    paths = Enum.map_join(linked, "\n", &Filesystem.virtual(&1.path))
    prompt <> "\n\nRead the following attached files with the workbench filesystem tools:\n" <> paths
  end

  defp dispatch(inst, %{acp_session_id: nil} = thread, id, prompt, [], user),
    do: Threads.open_run_thread(inst, thread, prompt, id, user)
  defp dispatch(inst, %{acp_session_id: nil} = thread, id, prompt, uploads, user) do
    with {:ok, thread} <- Threads.open_run_thread(inst, thread, nil, nil, user),
      do: Threads.send_run_prompt(thread.id, prompt, user, uploads, id)
  end
  defp dispatch(_, thread, id, prompt, uploads, user), do: Threads.send_run_prompt(thread.id, prompt, user, uploads, id)

  # Gateway calls act for the bound run's owner. Only an ordinary devbox has no run.
  def gateway_binding(%DevboxInstance{id: id, user_id: uid} = inst) do
    case DevboxInstance.run_binding(id) do
      {:ok, %AgentRun{user_id: ^uid} = run} ->
        with {:ok, _} <- allow(inst, Repo.preload(inst, :user).user, :read), do: {:ok, run}
      {:ok, %AgentRun{}} -> {:error, "the devbox and agent run owners differ"}
      result -> result
    end
  end

  def run_for_thread(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get_by(AgentRun, runner_type: :devbox, devbox_instance_session_id: id)
      _ -> nil
    end
  end

  def user_prompt(id, prompt, %User{} = user, attachments, opts \\ []) do
    case run_for_thread(id) do
      %AgentRun{} = run ->
        with {:ok, _} <- allow(Threads.get_thread!(id), user, :prompt),
             {:ok, text} <- run_prompt_text(prompt),
             text = attachment_prompt(text, attachments),
             {:ok, _} <- Agents.create_prompt(text, run.id, user, attachments),
          do: {:ok, Threads.get_thread!(id)}
      nil -> Threads.send_prompt(id, prompt, user, attachments, opts)
    end
  end

  defp attachment_prompt(text, [_ | _]) do
    case String.trim(text) do
      "" -> "See the attached files."
      _ -> text
    end
  end
  defp attachment_prompt(text, _), do: text

  defp run_prompt_text(text) when is_binary(text), do: {:ok, text}
  defp run_prompt_text(blocks) when is_list(blocks) do
    case Enum.all?(blocks, &match?(%{type: :text}, &1)) do
      true -> {:ok, Enum.map_join(blocks, "\n", & &1.text)}
      false -> {:error, "use file attachments or text to reprompt an agent run"}
    end
  end

  def cancel_prompt(id, user) do
    case run_for_thread(id) do
      %AgentRun{} = run ->
        with {:ok, thread} <- allow(Threads.get_thread!(id), user, :prompt),
             {:ok, _} <- Agents.cancel_agent_run(run.id, user),
          do: {:ok, thread}
      nil -> Threads.cancel_prompt(id, user)
    end
  end

end
