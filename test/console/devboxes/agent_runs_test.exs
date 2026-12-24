defmodule Console.Devboxes.AgentRunsTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.AI.Tool
  alias Console.AI.Tools.Workbench.CodingAgent
  alias Console.Devboxes
  alias Console.Devboxes.{AgentRuns, Control, Ingest, PullRequests}
  alias Console.Deployments.Agents
  alias Console.Federation.Documents
  alias Console.Schema.{AgentPrompt, Attachment, DevboxAgentRunTurn, DevboxInstance, DevboxInstanceSession, DevboxSnapshot}

  @repo "https://github.com/pluralsh/console.git"

  setup do
    insert(:scm_connection, default: true)
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    activity = insert(:workbench_job_activity, workbench_job: insert(:workbench_job, workbench: wb, user: user))
    box = insert(:devbox, create_bindings: [%{user_id: user.id}], allowed_repositories: [@repo])
    insert(:workbench_devbox, workbench: wb, devbox: box)
    runtime = insert(:agent_runtime, cluster: box.cluster, runner_type: :devbox, devbox: box, create_bindings: [%{user_id: user.id}])
    {:ok, user: user, wb: wb, activity: activity, box: box, runtime: runtime, cluster: box.cluster}
  end

  test "registration resolves cluster-local targets, retains them for policy updates, and permits switching back", c do
    attrs = %{name: "new", type: :claude}
    assert {:ok, %{runner_type: :kubernetes}} = Agents.upsert_agent_runtime(attrs, c.cluster)
    assert {:error, _} = Agents.upsert_agent_runtime(Map.merge(attrs, %{runner_type: :devbox}), c.cluster)
    assert {:error, _} = Agents.upsert_agent_runtime(Map.merge(attrs, %{devbox: c.box.name}), c.cluster)
    other = insert(:devbox)
    assert {:error, _} = Agents.upsert_agent_runtime(Map.merge(attrs, %{runner_type: :devbox, devbox: other.name}), c.cluster)
    dev = Map.merge(attrs, %{runner_type: :devbox, devbox: c.box.name})
    assert {:error, _} = Agents.upsert_agent_runtime(%{dev | type: :custom}, c.cluster)
    snap = snapshot(c)
    assert {:ok, configured} = Agents.upsert_agent_runtime(Map.put(dev, :snapshot_id, snap.id), c.cluster)
    assert configured.snapshot_id == snap.id
    assert {:ok, partial} = Agents.upsert_agent_runtime(%{name: "new", default: false}, c.cluster)
    assert {partial.runner_type, partial.devbox_id, partial.snapshot_id} == {:devbox, c.box.id, snap.id}
    assert {:ok, %{runner_type: :kubernetes, devbox_id: nil, snapshot_id: nil}} =
      Agents.upsert_agent_runtime(%{name: "new", runner_type: :kubernetes}, c.cluster)
  end

  test "admission reserves capacity, snapshots and identity atomically before an outbound call", c do
    snap = snapshot(c)
    c.runtime |> Ecto.Changeset.change(snapshot_id: snap.id) |> Repo.update!()
    reject(Control.Test, :create_instance, 2)
    assert {:ok, run} = create_run(c)
    inst = Devboxes.get_instance!(run.devbox_instance_id)
    assert run.runner_type == :devbox
    assert inst.managed_run_id == run.id
    assert {inst.devbox_id, inst.workbench_id, inst.user_id, inst.snapshot_id, inst.status} ==
      {c.box.id, c.wb.id, c.user.id, snap.id, :pending}
    assert inst.repositories == [@repo]
    assert {:ok, _} = Agents.upsert_agent_runtime(%{name: c.runtime.name, runner_type: :kubernetes}, c.cluster)
    assert refetch(run).runner_type == :devbox
  end

  test "standalone, restricted repositories, missing permissions, and a snapshot in another workbench fail before reserving", c do
    assert {:error, err} = Agents.create_agent_run(%{prompt: "Run", repository: @repo}, c.runtime.id, c.user)
    assert err =~ "workbench"
    assert {:error, _} = create_run(c, %{repository: "https://github.com/else/repo"})
    assert {:error, _} = create_run(c, %{mode: :review, followup_pr_url: "https://github.com/else/repo/pull/42"})
    assert {:error, _} = create_run(%{c | user: insert(:user)})
    other_wb = insert(:workbench)
    snap = snapshot(%{c | wb: other_wb})
    c.runtime |> Ecto.Changeset.change(snapshot_id: snap.id) |> Repo.update!()
    assert {:error, err} = create_run(c)
    assert err =~ "workbench"
    assert Repo.aggregate(DevboxInstance.for_workbench(c.wb.id), :count) == 0
  end

  test "a managed run cannot change the HTTPS port of an allowed repository", c do
    url = "https://github.com:8443/pluralsh/console.git"
    assert {:error, _} = create_run(c, %{repository: url})
    c.box |> Ecto.Changeset.change(allowed_repositories: [url]) |> Repo.update!()
    assert {:error, message} = create_run(c, %{repository: url})
    assert message =~ "HTTPS origin"
    assert Repo.aggregate(DevboxInstance.for_workbench(c.wb.id), :count) == 0
  end

  test "admission rejects snapshots with a different or unknown repository history", c do
    snap = snapshot(c)
    c.runtime |> Ecto.Changeset.change(snapshot_id: snap.id) |> Repo.update!()
    for scope <- [nil, "https://github.com/acme/other"] do
      refetch(snap) |> Ecto.Changeset.change(repository_scope: scope) |> Repo.update!()
      assert {:error, message} = create_run(c)
      assert message =~ "snapshot"
    end
  end

  test "a managed review accepts a pull request in its assigned repository", c do
    target = "https://github.com/pluralsh/console/pull/42"
    assert {:ok, %{followup_pr_url: ^target}} = create_run(c, %{mode: :review, followup_pr_url: target})
  end

  test "a new workbench write run can open its first pull request", c do
    Tool.context(user: c.user, runtime: c.runtime)
    tool = %CodingAgent{activity: c.activity, workbench: c.wb, job: c.activity.workbench_job}
    assert {:ok, task} = Tool.validate(tool, %{"mode" => "write", "repository" => @repo, "prompt" => "update the readme"})
    assert {:ok, run} = CodingAgent.implement(task)
    assert refetch(run).followup == false
    inst = running(run)
    checkout()
    assert {:ok, _} = Agents.update_agent_run(%{status: :running}, run.id, c.cluster)
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "initial", run.prompt, c.cluster)
    assert_first_pr(run, inst, c.cluster)
  end

  test "cluster status updates cannot grant, disable or clear user approval", c do
    {:ok, run} = create_run(c, %{approval: true})
    inst = running(run)
    checkout()
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "initial", "start", c.cluster)
    attrs = %{status: :pending_approval, approval: false, approved_at: DateTime.utc_now()}
    assert {:ok, %{status: :pending_approval, approval: true, approved_at: nil}} =
      Agents.update_agent_run(attrs, run.id, c.cluster)
    head = "devbox/run-#{run.id}"
    assert {:error, reason} = PullRequests.authorize_push(inst.id, @repo, head, c.cluster)
    assert reason =~ "must be approved"

    assert {:ok, %{approved_at: approved_at}} = Agents.approve_agent_run(run.id, c.user)
    assert {:ok, %{status: :running, approval: true, approved_at: ^approved_at}} =
      Agents.update_agent_run(%{status: :running, approved_at: nil}, run.id, c.cluster)
    assert {:ok, _} = PullRequests.authorize_push(inst.id, @repo, head, c.cluster)
  end

  test "a workload can only start turns for its own run on the same cluster", c do
    {:ok, run} = create_run(c)
    scope = %Console.Schema.AccessToken.Scope{apis: ["agent_run.write"], ids: [run.id]}
    principal = %{c.cluster | scopes: [scope]}
    other = %{c.cluster | scopes: [%{scope | ids: [Ecto.UUID.generate()]}]}
    {hash, mutation} =
      File.read!("go/client/generated/persisted-queries/queries.json")
      |> Jason.decode!()
      |> Map.fetch!("operations")
      |> Enum.find(fn {_, body} -> String.starts_with?(body, "mutation ReconcileDevboxAgentRunTurn ") end)

    assert Documents.allowed_http?(scope.apis, hash, nil)
    refute Documents.allowed_http?(["stack_run.write"], hash, nil)
    variables = %{"id" => run.id, "key" => "initial", "prompt" => "start"}
    turn = fn cluster ->
      Absinthe.run(mutation, Console.ExternalGraphQl, context: %{cluster: cluster}, variables: variables)
    end

    assert {:ok, %{errors: [_ | _]}} = turn.(other)
    assert {:ok, %{errors: [_ | _]}} = turn.(%{c.cluster | scopes: [%{scope | apis: ["stack_run.write"]}]})
    refute Repo.get_by(DevboxAgentRunTurn, agent_run_id: run.id)
    expect(Control.Test, :create_instance, fn _, _ -> {:error, :timeout} end)
    assert {:ok, %{data: %{"devboxAgentRunTurn" => %{"state" => "pending"}}}} = turn.(principal)
  end

  test "lost responses reuse one instance, thread and immutable prompt, and only its exact completion settles it", c do
    {:ok, run} = create_run(c)
    assert {:error, _} = AgentRuns.turn(run.id, "initial", "spoof", insert(:cluster))
    expect(Control.Test, :create_instance, 2, fn inst, %{agent_run: bound} ->
      assert inst.id == run.devbox_instance_id
      assert bound.id == run.id
      {:error, :timeout}
    end)
    assert {:ok, %{state: "pending"}} = AgentRuns.turn(run.id, "initial", "first task", c.cluster)
    assert {:ok, %{state: "pending"}} = AgentRuns.turn(run.id, "initial", "new text", c.cluster)
    inst = running(run)
    checkout()
    expect(Control.Test, :create_thread, fn _, thread, opts ->
      assert thread.cwd == "~/console"
      assert opts.prompt == [%{"type" => "text", "text" => "first task"}]
      send(self(), {:sent, thread.id, opts.prompt_id})
      {:error, :timeout}
    end)
    assert {:ok, %{state: "pending"}} = AgentRuns.turn(run.id, "initial", "first task", c.cluster)
    assert_received {:sent, thread_id, prompt_id}
    expect(Control.Test, :create_thread, fn _, thread, opts ->
      assert {thread.id, opts.prompt_id} == {thread_id, prompt_id}
      {:ok, %{session_id: "acp-1", prompt_accepted: true}}
    end)
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "initial", "first task", c.cluster)
    assert Repo.aggregate(DevboxInstanceSession.for_instance(inst.id), :count) == 1
    assert {:ok, %{state: "pending"}} = AgentRuns.turn(run.id, "babysit:new", "next", c.cluster)
    for {iid, tid, pid} <- [{inst.id, thread_id, Ecto.UUID.generate()}, {inst.id, Ecto.UUID.generate(), prompt_id},
                            {Ecto.UUID.generate(), thread_id, prompt_id}, {inst.id, nil, prompt_id}] do
      :ok = DevboxAgentRunTurn.settle(iid, tid, pid, :successful, nil)
    end
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "initial", "first task", c.cluster)
    :ok = DevboxAgentRunTurn.settle(inst.id, thread_id, prompt_id, :successful, nil)
    :ok = DevboxAgentRunTurn.settle(inst.id, thread_id, prompt_id, :failed, "late error")
    assert {:ok, %{state: "successful"}} = AgentRuns.turn(run.id, "initial", "first task", c.cluster)
    expect(Control.Test, :send_prompt, fn _, thread, _, [], [prompt_id: id] ->
      assert thread.id == thread_id and id != prompt_id
      :ok
    end)
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "babysit:new", "next", c.cluster)
  end

  test "a revert fails the running turn even if the prompt result arrives later", c do
    {:ok, run} = create_run(c)
    inst = running(run)
    checkout()
    assert {:ok, %{state: "running"} = turn} = AgentRuns.turn(run.id, "initial", "start", c.cluster)
    thread_id = refetch(run).devbox_instance_session_id
    report = %{instance_id: inst.id, status: :suspended, generation: 2}
    assert {:ok, _} = Ingest.report_instance_status(report, c.cluster)
    assert {:ok, _} = Ingest.report_instance_status(Map.merge(report, %{index_reset: true, generation: 1}), c.cluster)
    assert refetch(turn).state == "running"

    assert {:ok, _} = Ingest.report_instance_status(Map.merge(report, %{index_reset: true, generation: 3}), c.cluster)
    assert {:ok, %{state: "failed", error: error}} = AgentRuns.turn(run.id, "initial", "start", c.cluster)
    assert error =~ "reverted"
    :ok = DevboxAgentRunTurn.settle(inst.id, thread_id, turn.id, :successful, nil)
    assert refetch(turn).state == "failed"
  end

  test "a reset while waking the devbox preserves completed and undelivered turns", c do
    {:ok, run} = create_run(c)
    inst = running(run)
    checkout()
    {:ok, initial} = AgentRuns.turn(run.id, "initial", "start", c.cluster)
    :ok = DevboxAgentRunTurn.settle(inst.id, refetch(run).devbox_instance_session_id, initial.id, :successful, nil)
    expect(Control.Test, :send_prompt, fn _, _, _, _, _ -> {:error, :starting} end)
    assert {:ok, %{state: "pending", id: id}} = AgentRuns.turn(run.id, "analysis:1", "summarize", c.cluster)
    assert {:ok, _} = Ingest.report_instance_status(%{instance_id: inst.id, status: :running, index_reset: true}, c.cluster)
    assert refetch(initial).state == "successful"
    expect(Control.Test, :send_prompt, fn _, _, _, [], [prompt_id: ^id] -> :ok end)
    assert {:ok, %{state: "running", id: ^id}} = AgentRuns.turn(run.id, "analysis:1", "summarize", c.cluster)
  end

  test "refuses a restored checkout on a different branch and retains its failure", c do
    {:ok, run} = create_run(c)
    running(run)
    expect(Control.Test, :list_repositories, fn _ -> {:ok, [%{path: "/home/dev/console", remote: @repo, branch: "outdated"}]} end)
    reject(Control.Test, :create_thread, 3)
    assert {:ok, %{state: "failed", error: error}} = AgentRuns.turn(run.id, "initial", "go", c.cluster)
    assert error =~ "expected main"
    assert {:ok, %{state: "failed", error: ^error}} = AgentRuns.turn(run.id, "initial", "retry", c.cluster)
  end

  test "attached files use the bound workbench and an upload is dispatched with text under one ID", c do
    {:ok, run} = create_run(c)
    running(run)
    checkout()
    att(c, run, "/notes/readme.md")
    path = "/_plrl_/uploads/uuid/file.txt"
    att(c, run, path)
    wid = c.wb.id
    expect(Console.PseudoFS, :read_bytes, fn ^wid, ^path -> {:ok, "contents"} end)
    expect(Control.Test, :create_thread, fn _, _, %{prompt: nil, prompt_id: nil} -> {:ok, %{session_id: "acp-uploads"}} end)
    expect(Control.Test, :send_prompt, fn _, _, [%{"text" => text}], [%{name: "file.txt", data: "contents"}], [prompt_id: pid] ->
      assert text =~ "go"
      assert text =~ "/workbench/notes/readme.md"
      assert {:ok, _} = Ecto.UUID.cast(pid)
      :ok
    end)
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "initial", "go", c.cluster)
  end

  test "cross-workbench attachments cannot be dispatched", c do
    {:ok, run} = create_run(c)
    running(run)
    checkout()
    att(%{c | wb: insert(:workbench)}, run, "/notes/no.md")
    reject(Control.Test, :create_thread, 3)
    assert {:ok, %{state: "failed", error: error}} = AgentRuns.turn(run.id, "initial", "go", c.cluster)
    assert error =~ "workbench"
  end

  test "owner can reprompt a suspended devbox with a closed thread and no archive", c do
    {:ok, run} = create_run(c)
    inst = Devboxes.get_instance!(run.devbox_instance_id) |> Ecto.Changeset.change(status: :suspended) |> Repo.update!()
    thread = insert(:devbox_instance_session, instance: inst, status: :closed, user: c.user)
    run
    |> Ecto.Changeset.change(status: :successful, devbox_instance_session_id: thread.id)
    |> Ecto.Changeset.put_embed(:analysis, %{summary: "previous", analysis: "previous work"})
    |> Repo.update!()
    other = insert(:user)
    Repo.insert!(%Console.Schema.PolicyBinding{policy_id: c.wb.write_policy_id, user_id: other.id})
    assert {:error, _} = AgentRuns.cancel_prompt(thread.id, other)
    assert {:error, _} = AgentRuns.user_prompt(thread.id, "foreign", other, [])
    assert {:error, _} = Devboxes.Threads.update_queued_prompt(thread.id, Ecto.UUID.generate(), :cancel, nil, other)
    assert {:error, _} = Devboxes.Threads.delete_thread(thread.id, other)
    assert {:ok, _} = AgentRuns.user_prompt(thread.id, "resume", c.user, [])
    assert %{status: :pending, followup: true, analysis: nil} = refetch(run)
    prompt = Repo.get_by!(AgentPrompt, agent_run_id: run.id)
    expect(Control.Test, :resume_thread, fn %{status: :suspended}, sent -> assert sent.id == thread.id; :ok end)
    expect(Control.Test, :send_prompt, fn _, sent, _, [], _ -> assert sent.id == thread.id; :ok end)
    assert {:ok, %{state: "running"}} = AgentRuns.turn(run.id, "user:#{prompt.seq}", "resume", c.cluster)
    assert {:ok, %{status: :cancelled}} = Agents.cancel_agent_run(run.id, c.user)
    assert refetch(inst).status == :cancelled
    assert {:ok, %{status: :cancelled}} = Agents.update_agent_run(%{status: :successful}, run.id, c.cluster)
    assert {:error, _} = AgentRuns.user_prompt(thread.id, "late", c.user, [])
  end

  test "a terminal devbox needs a resumable instance and bound thread even with a session upload", c do
    {:ok, run} = create_run(c)
    inst = running(run)
    insert(:agent_run_upload, agent_run: run)
    {:ok, run} = update_record(run, %{status: :failed})
    assert {:error, "the bound devbox or thread has ended" <> _} = Agents.create_prompt("continue", run.id, c.user)

    thread = insert(:devbox_instance_session, instance: inst, user: c.user)
    {:ok, _} = update_record(run, %{devbox_instance_session_id: thread.id})
    {:ok, _} = update_record(inst, %{status: :completed})
    assert {:error, "the bound devbox or thread has ended" <> _} = Agents.create_prompt("continue", run.id, c.user)
    refute Repo.get_by(AgentPrompt, agent_run_id: run.id)
  end

  test "a reprompted write run can open its first PR after fresh approval but cannot open a second", c do
    {:ok, run} = create_run(c, %{approval: true})
    inst = running(run)
    thread = insert(:devbox_instance_session, instance: inst, user: c.user)
    run
    |> Ecto.Changeset.change(status: :successful, devbox_instance_session_id: thread.id, approved_at: DateTime.utc_now())
    |> Repo.update!()

    assert {:ok, _} = Agents.create_prompt("open a pull request", run.id, c.user)
    assert {:ok, %{followup: true, approved_at: nil}} = Agents.update_agent_run(%{status: :running}, run.id, c.cluster)
    attrs = %{repository: "console", thread_id: thread.id}
    assert {:error, reason} = PullRequests.create(inst.id, attrs, c.user)
    assert reason =~ "must be approved"
    assert {:error, reason} = PullRequests.managed_run(inst, thread, nil, :mcp)
    assert reason =~ "must be approved"
    assert {:ok, _} = Agents.approve_agent_run(run.id, c.user)
    assert {:error, _} = PullRequests.managed_run(inst, thread, insert(:user))
    expect(PullRequests, :spawn_job, fn fun when is_function(fun, 0) -> {:ok, self()} end)
    assert {:ok, %{status: :running}} = PullRequests.create(inst.id, attrs, c.user)
    assert_first_pr(run, inst, c.cluster)
    assert {:error, reason} = PullRequests.create(inst.id, attrs, c.user)
    assert reason =~ "already has a pull request"
    assert {:error, reason} = PullRequests.managed_run(inst, thread, nil, :mcp)
    assert reason =~ "already has a pull request"
  end

  test "an idle bound thread survives cancellation, can be reprompted, and a stale cancel leaves a finished run intact", c do
    {:ok, run} = create_run(c)
    inst = running(run)
    thread = insert(:devbox_instance_session, instance: inst, user: c.user)
    run |> Ecto.Changeset.change(status: :babysitting, devbox_instance_session_id: thread.id) |> Repo.update!()
    assert {:ok, %{status: :cancelled}} = Agents.cancel_agent_run(run.id, c.user)
    assert refetch(inst).status == :running
    assert {:ok, _} = Agents.create_prompt("continue", run.id, c.user)
    refetch(run) |> Ecto.Changeset.change(status: :successful) |> Repo.update!()
    assert {:error, _} = Agents.cancel_agent_run(run.id, c.user)
    assert refetch(run).status == :successful
    assert refetch(inst).status == :running
  end

  test "a late successful update requeues a concurrently submitted user prompt until its turn finishes", c do
    {:ok, run} = create_run(c)
    running(run)
    checkout()
    assert {:ok, initial} = AgentRuns.turn(run.id, "initial", "start", c.cluster)
    run = refetch(run)
    :ok = DevboxAgentRunTurn.settle(run.devbox_instance_id, run.devbox_instance_session_id, initial.id, :successful, nil)
    assert {:ok, _} = Agents.create_prompt("one more", run.id, c.user)
    assert {:ok, %{status: :pending, usage: nil}} = Agents.update_agent_run(%{status: :successful, usage: %{input: 100}}, run.id, c.cluster)
    prompt = Repo.get_by!(AgentPrompt, agent_run_id: run.id)
    assert {:ok, follow} = AgentRuns.turn(run.id, "user:#{prompt.seq}", "one more", c.cluster)
    :ok = DevboxAgentRunTurn.settle(run.devbox_instance_id, run.devbox_instance_session_id, follow.id, :successful, nil)
    assert {:ok, %{status: :successful}} = Agents.update_agent_run(%{status: :successful}, run.id, c.cluster)
  end

  test "a runtime snapshot and one awaiting restore cannot be deleted from under a scheduled run", c do
    snap = snapshot(c)
    c.runtime |> Ecto.Changeset.change(snapshot_id: snap.id) |> Repo.update!()
    reject(Control.Test, :delete_snapshot, 1)
    assert {:error, _} = Devboxes.delete_snapshot(snap.id, admin_user())
    assert {:ok, run} = create_run(c)
    assert {:ok, _} = Agents.upsert_agent_runtime(%{name: c.runtime.name, runner_type: :kubernetes}, c.cluster)
    assert {:error, _} = Devboxes.delete_snapshot(snap.id, admin_user())
    assert refetch(snap)
    assert {:ok, _} = Agents.cancel_agent_run(run.id, c.user)
    assert Devboxes.get_instance!(run.devbox_instance_id).status == :cancelled
  end

  test "the harness uses the devbox's checkout SCM connection", c do
    runtime_conn = insert(:scm_connection)
    box_conn = insert(:scm_connection)
    insert(:devbox_scm_connection, devbox: c.box, connection: box_conn)
    c.runtime |> Ecto.Changeset.change(connection_id: runtime_conn.id) |> Repo.update!()
    {:ok, run} = create_run(c)
    assert Agents.scm_connection(run).id == box_conn.id
  end

  test "an operator deadline terminates its active devbox turn", c do
    {:ok, run} = create_run(c)
    running(run)
    checkout()
    assert {:ok, turn} = AgentRuns.turn(run.id, "initial", "start", c.cluster)
    assert {:ok, %{status: :failed}} = Agents.update_agent_run(%{status: :failed, error: "deadline exceeded"}, run.id, c.cluster)
    assert refetch(turn).state == "cancelled"
    assert %{status: :cancelled, status_reason: "deadline exceeded"} = Devboxes.get_instance!(run.devbox_instance_id)
  end

  test "the turn mutation only permits its owning cluster", c do
    {:ok, run} = create_run(c)
    query = """
    mutation Turn($run: ID!) {
      devboxAgentRunTurn(id: $run, key: "initial", prompt: "task") { state error }
    }
    """
    assert {:ok, %{errors: [_ | _]}} = run_query(query, %{"run" => run.id}, %{current_user: c.user})
    assert {:ok, %{errors: [_ | _]}} = run_query(query, %{"run" => run.id}, %{cluster: insert(:cluster)})
    assert {:ok, %{data: %{"devboxAgentRunTurn" => %{"state" => "pending"}}}} =
      run_query(query, %{"run" => run.id}, %{cluster: c.cluster})
  end

  test "launch verifies agent availability, selected model and capacity", c do
    model = %Console.Schema.WorkbenchJob.Modes.Model{provider: :anthropic, model: "unavailable"}
    c.runtime |> Ecto.Changeset.change(model: model) |> Repo.update!()
    assert {:error, msg} = create_run(c)
    assert msg =~ "model"
    refetch(c.runtime) |> Ecto.Changeset.change(model: nil) |> Repo.update!()
    [agent] = c.box.agents
    c.box |> Console.Schema.Devbox.changeset(%{agents: [%{id: agent.id, type: :claude, probe_status: :missing}]}) |> Repo.update!()
    assert hd(refetch(c.box).agents).probe_status == :missing
    assert {:error, msg} = create_run(c)
    assert msg =~ "missing"
    refetch(c.box) |> Console.Schema.Devbox.changeset(%{agents: [%{id: agent.id, type: :claude, probe_status: :ok}], max_instances: 1}) |> Repo.update!()
    assert {:ok, _} = create_run(c)
    assert {:error, msg} = create_run(c)
    assert msg =~ "limit"
  end

  defp create_run(c, attrs \\ %{}) do
    Agents.create_agent_run(Map.merge(%{repository: @repo, branch: "main", prompt: "task", activity: c.activity}, attrs), c.runtime.id, c.user)
  end

  defp assert_first_pr(run, inst, cluster) do
    attrs = %{title: "Update the readme", repository: @repo, base_branch: "main", head_branch: "devbox/run-#{run.id}"}
    expect(Console.Deployments.Pr.Dispatcher, :pr, fn _, _, _, _, _, _, _ ->
      {:ok, %{url: "https://github.com/pluralsh/console/pull/42", title: attrs.title}}
    end)
    assert {:ok, pr} = Ingest.devbox_pull_request(attrs, inst.id, refetch(run).devbox_instance_session_id, cluster)
    assert pr.agent_run_id == run.id
  end

  defp snapshot(c) do
    %DevboxSnapshot{}
    |> DevboxSnapshot.changeset(%{name: "saved", repository_scope: @repo, devbox_id: c.box.id, workbench_id: c.wb.id, status: :ready})
    |> Repo.insert!()
  end

  defp att(c, run, path) do
    %Attachment{}
    |> Attachment.changeset(%{workbench_id: c.wb.id, agent_run_id: run.id, path: path, filename: Path.basename(path), size: 8})
    |> Repo.insert!()
  end

  defp running(run), do: Devboxes.get_instance!(run.devbox_instance_id) |> Ecto.Changeset.change(status: :running) |> Repo.update!()

  describe "#bind_instance/1" do
    test "a devbox-backed run claims its instance, which never moves to another run" do
      inst = insert(:devbox_instance)
      run = insert(:agent_run, runner_type: :devbox, devbox_instance_id: inst.id)
      {:ok, _} = AgentRuns.bind_instance(run)
      assert refetch(inst).managed_run_id == run.id

      # idempotent for its own run, and once that run's pruned, no other run can take the instance over
      {:ok, _} = AgentRuns.bind_instance(run)
      Console.Repo.delete!(run)
      other = insert(:agent_run, runner_type: :devbox, devbox_instance_id: inst.id)
      {:error, msg} = AgentRuns.bind_instance(other)
      assert msg =~ "cannot be rebound"
      assert refetch(inst).managed_run_id == run.id
    end

    test "kubernetes runs don't touch any instance" do
      run = insert(:agent_run, runner_type: :kubernetes)
      {:ok, ^run} = AgentRuns.bind_instance(run)
    end
  end

  defp checkout do
    expect(Control.Test, :list_repositories, fn _ -> {:ok, [%{path: "/home/dev/console", remote: @repo, branch: "main"}]} end)
  end
end
