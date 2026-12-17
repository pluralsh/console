defmodule Console.Devboxes.SessionRecoveryTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes.{Control, Ingest, SessionRecovery}
  alias Console.Schema.DevboxInstanceSession, as: Session

  setup do
    inst = insert(:devbox_instance, status: :running)
    old = insert(:devbox_instance_session, instance: inst, revision: 23, entity_count: 7)
    %{inst: inst, old: old}
  end

  test "a suspended reset waits for resume, then checks the inventory", %{inst: inst, old: old} do
    test = self()
    stub(Console.PubSub.Broadcaster, :notify, fn event ->
      send(test, {:event, event})
      :ok
    end)
    cluster = inst.devbox.cluster
    {:ok, _} = Ingest.report_instance_status(%{instance_id: inst.id, status: :suspended, index_reset: true}, cluster)
    refute Console.Repo.exists?(Console.Schema.DevboxInstance.with_pending_recovery())
    expect(Control.Test, :session_inventory, fn %{status: :running} -> {:ok, []} end)
    {:ok, _} = Ingest.report_instance_status(%{instance_id: inst.id, status: :running}, cluster)
    assert_receive {:event, %Console.PubSub.DevboxThreadUpdated{item: %{recovery: %{"missing" => true}}}}, 2000
    assert %{"missing" => true} = refetch(old).recovery
  end

  test "only a complete inventory can establish absence after incremental replay", %{inst: inst, old: old} do
    kept = insert(:devbox_instance_session, instance: inst, revision: 30)
    waiting = insert(:devbox_instance_session, instance: inst, revision: 1, acp_session_id: nil)
    reserved = insert(:devbox_instance_session, instance: inst, revision: 0, acp_session_id: nil)
    subagent = insert(:devbox_instance_session, instance: inst, kind: :subagent)
    deleted = insert(:devbox_instance_session, instance: inst, status: :deleted)
    {:ok, _} = Ingest.reset_index(inst)
    fresh = insert(:devbox_instance_session, instance: inst)
    assert {:ok, %{sessions_applied: 1}} = report(inst, kept)
    assert %{revision: 0, entity_count: 7, recovery: %{"token" => _}} = refetch(old)
    for reason <- [:starting, :not_connected, :suspended, :timeout, :incomplete] do
      expect(Control.Test, :session_inventory, fn _ -> {:error, reason} end)
      assert :defer = SessionRecovery.reconcile(inst)
      refute Session.display_error(refetch(old))
    end
    expect(Control.Test, :session_inventory, fn _ -> {:ok, [%{kind: :SESSION_KIND_THREAD}]} end)
    assert :defer = SessionRecovery.reconcile(inst)
    assert Console.Repo.exists?(Console.Schema.DevboxInstance.with_pending_recovery())
    expect(Control.Test, :session_inventory, fn _ -> {:ok, [row(kept), row(waiting)]} end)
    assert :ok = SessionRecovery.reconcile(inst)
    assert %{"reason" => "SESSION_UNAVAILABLE"} = Session.display_error(refetch(old))
    refute Console.Repo.exists?(Console.Schema.DevboxInstance.with_pending_recovery())
    assert %{revision: 11, entity_count: 4, status: :active} = refetch(kept)
    for thread <- [kept, waiting, reserved, fresh, subagent, deleted], do: refute(refetch(thread).recovery)
    assert :ok = SessionRecovery.reconcile(inst)
    assert {:ok, _} = report(inst, old)
    refute refetch(old).recovery
  end

  test "an empty confirmed inventory preserves queued text outside the active queue", %{inst: inst} do
    thread = insert(:devbox_instance_session, instance: inst, queued_prompts: [
      %Session.QueuedPrompt{prompt_id: "p", text: "keep me", attachments: ["notes.txt"]}
    ])
    {:ok, _} = Ingest.reset_index(inst)
    {:ok, _} = Ingest.reset_index(inst)
    expect(Control.Test, :session_inventory, fn _ -> {:ok, []} end)
    assert :ok = SessionRecovery.reconcile(inst)
    assert refetch(thread).queued_prompts == []
    assert %{"queue" => [%{"text" => "keep me", "attachments" => ["notes.txt"]}]} = Session.display_error(refetch(thread))
  end

  test "an in-flight inventory cannot overwrite a positive row or a second reset", %{inst: inst, old: old} do
    {:ok, _} = Ingest.reset_index(inst)
    expect(Control.Test, :session_inventory, fn _ ->
      {:ok, _} = report(inst, old)
      {:ok, []}
    end)
    assert :ok = SessionRecovery.reconcile(inst)
    refute refetch(old).recovery

    {:ok, _} = Ingest.reset_index(inst)
    expect(Control.Test, :session_inventory, fn _ ->
      {:ok, _} = Ingest.reset_index(inst)
      {:ok, []}
    end)
    assert :ok = SessionRecovery.reconcile(inst)
    assert %{"token" => _} = refetch(old).recovery
  end

  test "a suspension during the RPC invalidates the response", %{inst: inst, old: old} do
    {:ok, _} = Ingest.reset_index(inst)
    expect(Control.Test, :session_inventory, fn _ ->
      {:ok, _} = Ingest.report_instance_status(%{instance_id: inst.id, status: :suspended}, inst.devbox.cluster)
      {:ok, []}
    end)
    assert :ok = SessionRecovery.reconcile(inst)
    assert %{"token" => _} = refetch(old).recovery
    assert :ok = SessionRecovery.reconcile(refetch(inst))
  end

  defp row(thread), do: %{kind: :SESSION_KIND_THREAD, thread_id: thread.id, session_id: thread.acp_session_id}
  defp report(inst, thread) do
    row = Map.merge(row(thread), %{revision: 11, entity_count: 4})
    Ingest.upsert_instance_index(%{instance_id: inst.id, sessions: [row]}, inst.devbox.cluster)
  end
end
