defmodule Console.Devboxes.ManagedInstanceAccessTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes
  alias Console.Devboxes.{AgentRuns, Control, Credentials, Ingest, PullRequests, Threads, Workspace}
  alias Console.Schema.{AgentRun, DevboxInstance}

  setup do
    owner = insert(:user)
    reader = insert(:user)
    writer = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: owner.id}, %{user_id: reader.id}], write_bindings: [%{user_id: writer.id}])
    inst = insert(:devbox_instance, workbench: wb, user: owner)
    root = insert(:devbox_instance_session, instance: inst, user: owner)
    other_thread = insert(:devbox_instance_session, instance: inst, user: reader)
    interaction = insert(:devbox_instance_interaction, session: other_thread, instance: inst)
    run = insert(:agent_run, user: owner, runtime: build(:agent_runtime, cluster: inst.devbox.cluster),
                 runner_type: :devbox, devbox_instance_id: inst.id, devbox_instance_session_id: root.id)
    {:ok, owner: owner, reader: reader, writer: writer, inst: inst, root: root, thread: other_thread, interaction: interaction, run: run}
  end

  test "readers and writers can view the native thread without acquiring an execution channel", c do
    reject(Control.Test, :write_file, 4)
    reject(Control.Test, :open_stream, 3)
    reject(Control.Test, :add_repository, 2)
    reject(Control.Test, :respond, 3)
    reject(Control.Test, :create_thread, 3)
    reject(Control.Test, :send_prompt, 5)
    reject(Control.Test, :fork_thread, 3)
    reject(Control.Test, :delete_thread, 2)
    for user <- [c.reader, c.writer] do
      assert {:ok, _} = Devboxes.fetch_instance(c.inst.id, user)
      assert {:ok, _} = Threads.fetch_thread(c.root.id, user)
      assert {:error, _} = Workspace.write_file(c.inst.id, "~/notes", "notes", nil, user)
      for kind <- [:terminal, :vnc, :preview] do
        assert {:error, _} = Workspace.open_stream(c.inst.id, kind, %{port: 8000}, user)
      end
      assert {:error, _} = Threads.add_repository(c.inst.id, c.run.repository, user)
      assert {:error, _} = Threads.respond(c.interaction.id, %{action: :accept}, user)
      assert {:error, _} = Threads.create_thread(%{}, c.inst.id, user)
      assert {:error, _} = Threads.open_run_thread(c.inst, c.root, "notes", Ecto.UUID.generate(), user)
      assert {:error, _} = Threads.import_thread(%{agent: :claude, session_id: "other"}, c.inst.id, user)
      assert {:error, _} = Threads.fork_thread(c.thread.id, %{}, user)
      assert {:error, _} = Threads.delete_thread(c.thread.id, user)
      assert {:error, _} = AgentRuns.user_prompt(c.thread.id, "continue", user, [])
      assert {:error, _} = AgentRuns.cancel_prompt(c.thread.id, user)
      assert {:error, _} = Devboxes.create_snapshot(%{name: "copy"}, c.inst.id, user)
      assert {:error, _} = Devboxes.ping_instance(c.inst.id, user)
      assert {:error, _} = Devboxes.suspend_instance(c.inst.id, user)
      assert {:error, _} = Devboxes.cancel_instance(c.inst.id, user)
    end
  end

  test "the run owner can use native controls and instance credentials within their workbench", c do
    assert {:ok, _} = Workspace.write_file(c.inst.id, "~/notes", "notes", nil, c.owner)
    assert {:ok, _} = Threads.create_thread(%{}, c.inst.id, c.owner)
    assert {:ok, [%{token: token}]} = Ingest.get_instance_credentials(c.inst.id, [%{kind: :console}], c.inst.devbox.cluster)
    for scope <- ["workbench_mcp", "workbench_files", "ai_proxy"] do
      assert {:ok, inst} = Credentials.verify(token, scope)
      assert inst.id == c.inst.id
    end
  end

  test "owner mutations and credentials require current workbench access", c do
    %{read_policy_id: read} = c.inst.workbench
    Console.Repo.get_by!(Console.Schema.PolicyBinding, policy_id: read, user_id: c.owner.id) |> Console.Repo.delete!()
    assert {:error, _} = Devboxes.cancel_instance(c.inst.id, c.owner)
    assert {:error, _} = PullRequests.authorize_push(c.inst.id, c.run.repository, PullRequests.push_branch(c.run), c.inst.devbox.cluster)
    assert {:error, _} = AgentRuns.cancel_prompt(c.root.id, c.owner)
    assert {:error, _} = Workspace.write_file(c.inst.id, "~/notes", "notes", nil, c.owner)
    assert {:error, _} = Ingest.get_instance_credentials(c.inst.id, [%{kind: :console}], c.inst.devbox.cluster)
  end

  test "an orphaned instance keeps its origin and cannot fall back to ordinary prompt, PR or token privileges", c do
    assert refetch(c.inst).managed_run_id == c.run.id
    assert {:ok, %{id: rid}} = DevboxInstance.run_binding(c.inst.id)
    assert rid == c.run.id
    assert {:ok, [%{token: token}]} = Ingest.get_instance_credentials(c.inst.id, [%{kind: :console}], c.inst.devbox.cluster)
    assert {:ok, _} = Credentials.verify_ai_proxy(token)
    Console.Repo.delete!(c.run)
    assert refetch(c.inst).managed_run_id == rid
    assert {:error, _} = DevboxInstance.run_binding(c.inst.id)
    reject(&PullRequests.spawn_job/1)
    reject(Control.Test, :send_prompt, 5)
    assert {:error, _} = PullRequests.create(c.inst.id, %{repository: "console"}, c.owner)
    assert {:error, _} = PullRequests.managed_run(c.inst, c.root, nil, :mcp)
    assert {:error, _} = PullRequests.authorize_push(c.inst.id, c.run.repository, PullRequests.push_branch(c.run), c.inst.devbox.cluster)
    assert {:error, _} = AgentRuns.user_prompt(c.root.id, "continue", c.owner, [])
    assert {:error, _} = Threads.open_run_thread(c.inst, c.root, "notes", Ecto.UUID.generate(), c.owner)
    assert {:error, _} = Threads.respond(c.interaction.id, %{action: :accept}, c.owner)
    assert {:error, _} = Ingest.list_devbox_pull_requests(c.inst.id, nil, c.inst.devbox.cluster)
    assert {:error, _} = Ingest.list_devbox_pull_requests(c.inst.id, "https://github.com/pluralsh/console/pull/42", c.inst.devbox.cluster)
    assert {:error, _} = Ingest.get_instance_credentials(c.inst.id, [%{kind: :console}], c.inst.devbox.cluster)
    assert {:error, _} = Credentials.verify(token, "workbench_mcp")
    assert {:error, _} = Credentials.verify_ai_proxy(token)
  end

  test "retention keeps a live binding past normal expiry until the instance ends", c do
    long_ago = Timex.now() |> Timex.shift(days: -20)
    Console.Repo.update_all(AgentRun.for_ids([c.run.id]), set: [inserted_at: long_ago])
    assert !Console.Repo.exists?(AgentRun.for_ids([c.run.id]) |> AgentRun.expired())
    c.inst |> Ecto.Changeset.change(status: :completed) |> Console.Repo.update!()
    assert Console.Repo.exists?(AgentRun.for_ids([c.run.id]) |> AgentRun.expired())
  end

  test "ordinary devboxes in the same workbench retain collaborative use", c do
    inst = insert(:devbox_instance, workbench: c.inst.workbench, user: c.owner)
    assert {:ok, nil} = DevboxInstance.run_binding(inst.id)
    assert {:ok, _} = Workspace.write_file(inst.id, "~/notes", "notes", nil, c.reader)
    assert {:ok, thread} = Threads.create_thread(%{}, inst.id, c.reader)
    assert {:ok, _} = AgentRuns.user_prompt(thread.id, "continue", c.writer, [])
    assert {:ok, _} = Devboxes.cancel_instance(inst.id, c.writer)
  end
end
