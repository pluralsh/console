defmodule Console.Devboxes.Ingest do
  @console_interaction_prefix Console.Schema.DevboxInstanceInteraction.console_prefix()

  @moduledoc """
  Everything the devbox gateway reports through `devbox.v1.Ingest` (relayed by KAS, which stamps the cluster it
  verified).  Every function takes that cluster and checks the named instance, snapshot or box belongs to it.

  Request maps use the proto field names, snake_case and atom-keyed, as decoded by the gRPC server.  Enum values may
  be plain atoms (`:running`) or proto enum atoms (`:INSTANCE_STATUS_RUNNING`).
  """
  use Console.Services.Base
  use Nebulex.Caching
  require Logger
  import Console.Deployments.Pr.Git, only: [backfill_token: 1, to_http: 2]
  alias Console.PubSub
  alias Console.Devboxes
  alias Console.Prom.Tokens
  alias Console.Devboxes.{Acp, AgentCredentials, Credentials, DeltaPublisher, Live}
  alias Console.Deployments.Pr.Dispatcher
  alias Console.Deployments.{Clusters, Workbenches}
  alias Console.Schema.{
    AgentRun,
    Cluster,
    Devbox,
    DevboxAgentRunTurn,
    DevboxInstance,
    DevboxInstanceSession,
    DevboxInstanceInteraction,
    DevboxSnapshot,
    PullRequest,
    ScmConnection,
    User
  }

  @multilevel_adapter Console.conf(:multilevel_cache)
  @heartbeat_interval 30

  @type error :: Console.error

  @doc """
  `Ingest.RegisterGateway`: returns the cluster and the live instances console expects, with their leases.
  """
  @spec register_gateway(map, Cluster.t) :: {:ok, map}
  def register_gateway(_attrs, %Cluster{id: cluster_id}) do
    instances =
      DevboxInstance.for_cluster(cluster_id)
      |> DevboxInstance.live()
      |> Repo.all()
      |> Enum.map(&summary/1)

    {:ok, %{cluster_id: cluster_id, heartbeat_interval_seconds: @heartbeat_interval, instances: instances}}
  end

  defp summary(%DevboxInstance{} = inst) do
    %{
      instance_id: inst.id,
      devbox_id: inst.devbox_id,
      status: inst.status,
      leases: Devboxes.leases(inst),
      lease_generation: inst.lease_generation
    }
  end

  @doc """
  `Ingest.Heartbeat`: refreshes each instance's idle state and returns the ids console doesn't know or has ended,
  which the gateway garbage-collects.
  """
  @spec heartbeat(map, Cluster.t) :: {:ok, %{unknown_instance_ids: [binary]}}
  def heartbeat(%{instances: [_ | _] = beats}, %Cluster{id: cluster_id}) do
    ids = Enum.map(beats, & &1.instance_id)
    known =
      DevboxInstance.for_cluster(cluster_id)
      |> DevboxInstance.for_ids(ids)
      |> Repo.all()
      |> Map.new(& {&1.id, &1})

    Enum.each(beats, fn beat ->
      case Map.get(known, beat.instance_id) do
        %DevboxInstance{} = inst -> heartbeat_instance(inst, beat)
        _ -> :ok
      end
    end)

    unknown = Enum.reject(ids, fn id -> match?(%DevboxInstance{}, known[id]) && !DevboxInstance.terminal?(known[id]) end)
    {:ok, %{unknown_instance_ids: unknown}}
  end
  def heartbeat(_, _), do: {:ok, %{unknown_instance_ids: []}}

  # under the row lock, like status reports: a heartbeat carries the gateway's last idle state, which a status report
  # committed meanwhile can have overtaken, and writing it would take clients back to it (a box shown still preparing
  # its worktrees after it finished, say) until the next change
  defp heartbeat_instance(%DevboxInstance{id: id}, %{idle: %{} = idle}) do
    start_transaction()
    |> add_operation(:instance, fn _ -> {:ok, Repo.get(DevboxInstance.with_lock(), id)} end)
    |> add_operation(:update, fn
      %{instance: %DevboxInstance{status: status} = inst} ->
        case awake?(status) and this_run?(inst, idle) and newer_idle?(inst, idle) do
          true ->
            inst
            |> DevboxInstance.changeset(%{idle_state: idle_state(idle)})
            |> Repo.update()
          false -> {:ok, nil}
        end
      _ -> {:ok, nil}
    end)
    |> execute()
    |> case do
      {:ok, %{instance: old, update: %DevboxInstance{} = new}} -> notify_idle({:ok, new}, old)
      _ -> :ok
    end
  end
  defp heartbeat_instance(_, _), do: :ok

  defp awake?(status), do: status in ~w(running snapshotting)a

  # a suspend deadline from before the instance last woke is an earlier run's, held over by the gateway
  defp this_run?(%DevboxInstance{awake_since: %DateTime{} = since}, idle) do
    case Acp.timestamp(Acp.get(idle, :suspend_at)) do
      %DateTime{} = at -> DateTime.compare(at, since) != :lt
      _ -> true
    end
  end
  defp this_run?(_, _), do: true

  # an idle state the daemon evaluated before the stored one is stale: reports and heartbeats can arrive out of order
  defp newer_idle?(%DevboxInstance{idle_state: %{evaluated_at: %DateTime{} = stored}}, idle) do
    case Acp.timestamp(Acp.get(idle, :evaluated_at)) do
      %DateTime{} = at -> DateTime.compare(at, stored) != :lt
      _ -> true
    end
  end
  defp newer_idle?(_, _), do: true

  @doc """
  `Ingest.ReportInstanceStatus`: applies a state machine transition reported by the gateway.  Reports with an older
  generation are ignored, ended instances stay ended (cancelled wins over a late running) and invalid transitions
  only update the idle state.  A report with `index_reset` (the box was reverted to an earlier snapshot) also resets
  the instance's index, see `reset_index/1`.  Returns console's view of the instance.
  """
  @spec report_instance_status(map, Cluster.t) :: {:ok, DevboxInstance.t} | error
  def report_instance_status(%{instance_id: id} = attrs, %Cluster{} = cluster) do
    start_transaction()
    |> add_operation(:owned, fn _ -> owned(id, cluster) end)
    |> add_operation(:instance, fn _ -> {:ok, Repo.get!(DevboxInstance.with_lock(), id)} end)
    |> add_operation(:update, fn %{instance: inst} -> apply_status(inst, attrs) end)
    |> add_operation(:reset, fn %{update: update} -> maybe_reset_index(update, attrs) end)
    |> execute()
    |> case do
      {:ok, %{instance: old, update: update, reset: reset}} ->
        publish_reset(reset)
        case {update, reset} do
          {_, {inst, _}} -> Devboxes.notify({:ok, inst}, :update)
          {{:changed, inst}, _} -> Devboxes.notify({:ok, inst}, :update)
          # a report whose transition doesn't apply still records its idle state, which clients show
          {{:unchanged, inst}, _} -> notify_idle({:ok, inst}, old)
          {{_, inst}, _} -> {:ok, inst}
        end
      err -> err
    end
  end

  defp maybe_reset_index({change, %DevboxInstance{} = inst}, %{index_reset: true}) when change in ~w(changed unchanged)a,
    do: reset_index(inst)
  defp maybe_reset_index(_, _), do: {:ok, nil}

  @doc """
  Resets an instance's index after its box was reverted to an earlier snapshot, which kills its agents and restarts
  its revisions from what its home last persisted: running turns fail, threads go idle, pending interactions expire,
  the aggregate clears, and every revision drops to zero so the box's next index applies whatever it reports.
  Returns the updated instance and the threads and interactions whose state changed.
  """
  @spec reset_index(DevboxInstance.t) :: {:ok, {DevboxInstance.t, %{sessions: list, interactions: list}}} | error
  def reset_index(%DevboxInstance{id: id} = inst) do
    now = DateTime.utc_now()
    stuck =
      DevboxInstanceSession.for_instance(id)
      |> Repo.all()
      |> Enum.filter(&stuck?/1)

    # console's own interactions (mcp approvals) don't live on the box, so a revert has nothing to expire of them
    pending =
      DevboxInstanceInteraction.for_instance(id)
      |> DevboxInstanceInteraction.from_daemon()
      |> DevboxInstanceInteraction.pending()
      |> Repo.all()

    with {:ok, sessions} <- upsert_rows(stuck, &unstick/1) do
      if inst.managed_run_id do
        DevboxAgentRunTurn.fail_running(inst.managed_run_id, "the devbox reverted to a snapshot during the turn")
      end

      Repo.update_all(DevboxInstanceSession.for_instance(id), set: [revision: 0])
      DevboxInstanceInteraction.for_instance(id)
      |> DevboxInstanceInteraction.from_daemon()
      |> DevboxInstanceInteraction.pending()
      |> Repo.update_all(set: [state: :expired, answered_at: now])
      Repo.update_all(DevboxInstanceInteraction.for_instance(id), set: [revision: 0])
      sessions = Enum.map(sessions, &%{&1 | revision: 0})
      interactions = Enum.map(pending, &%{&1 | state: :expired, answered_at: now, revision: 0})
      reset_aggregate(inst)
      |> when_ok(& {&1, %{sessions: sessions, interactions: interactions}})
    end
  end

  defp unstick(%DevboxInstanceSession{} = session) do
    session
    |> DevboxInstanceSession.changeset(%{foreground_state: :idle, status: unstuck_status(session), queued_prompts: [], background_work: nil})
    |> Repo.update()
  end

  defp reset_aggregate(inst) do
    inst
    |> DevboxInstance.changeset(%{index_revision: 0, foreground_state: :idle, running_threads: 0, waiting_threads: 0})
    |> Repo.update()
  end

  defp stuck?(%DevboxInstanceSession{foreground_state: fg}) when fg in ~w(running requires_action)a, do: true
  defp stuck?(%DevboxInstanceSession{status: :waiting}), do: true
  defp stuck?(%DevboxInstanceSession{queued_prompts: [_ | _]}), do: true
  defp stuck?(%DevboxInstanceSession{background_work: %{} = work}) when map_size(work) > 0, do: true
  defp stuck?(_), do: false

  defp unstuck_status(%DevboxInstanceSession{status: :waiting}), do: :active
  defp unstuck_status(%DevboxInstanceSession{status: status}), do: status

  defp publish_reset({%DevboxInstance{} = inst, %{sessions: sessions} = rows}) do
    Enum.each(sessions, &Live.notify(PubSub.DevboxThreadUpdated, &1))
    publish_index(inst.id, Map.merge(aggregate_changes(inst), rows))
  end
  defp publish_reset(_), do: :ok

  defp apply_status(%DevboxInstance{status_generation: gen} = inst, %{generation: new}) when is_integer(new) and new > 0 and new <= gen,
    do: {:ok, {:stale, inst}}
  defp apply_status(%DevboxInstance{status: status} = inst, _) when status in ~w(completed failed cancelled)a,
    do: {:ok, {:ended, inst}}
  defp apply_status(%DevboxInstance{} = inst, attrs) do
    status = enum(attrs[:status], "instance_status_")
    base = drop_nils(%{
      status_generation: attrs[:generation],
      actor_ref: blank(attrs[:actor_id]),
      image_digest: blank(attrs[:image_digest]),
      template_revision: attrs[:template_revision] && to_string(attrs[:template_revision]),
      daemon_version: blank(attrs[:daemon_version]),
      idle_state: attrs[:idle] && this_run?(inst, attrs[:idle]) && newer_idle?(inst, attrs[:idle]) && idle_state(attrs[:idle]) || nil
    })
    |> Map.merge(crash(attrs))
    |> Map.merge(rebase_attrs(inst, attrs))
    # every report of a gateway's record carries the deadline of a forced update, so one without clears it
    |> Map.put(:update_deadline_at, Acp.timestamp(attrs[:update_deadline]))

    case status && DevboxInstance.can_transition?(inst.status, status) do
      true ->
        # idleness belongs to one awake run: what's reported with a suspend or a resume is the last run's, and
        # the resumed daemon reports its own
        base = if awake?(inst.status) and awake?(status), do: base, else: Map.put(base, :idle_state, idle_state(%{}))
        inst
        |> DevboxInstance.changeset(Map.merge(base, %{status: status, status_reason: status_reason(attrs)}))
        |> Repo.update()
        |> when_ok(&revoke_if_ended/1)
        |> when_ok(& {:changed, &1})
      _ ->
        inst
        |> DevboxInstance.changeset(base)
        |> Repo.update()
        |> when_ok(& {:unchanged, &1})
    end
  end

  # The box crashed and was reverted to its last snapshot: recorded so the people working in it are told why their work
  # since then is gone. Only the revert's report carries it, and nothing clears it; clients show it while it's recent.
  defp crash(%{crash: reason} = attrs) when is_binary(reason) and byte_size(reason) > 0,
    do: %{crashed_at: Acp.timestamp(attrs[:observed_at]) || DateTime.utc_now(), crash_reason: String.slice(reason, 0, 255)}
  defp crash(_), do: %{}

  # The gateway repeats the outcome of the instance's last move to another template revision with every report,
  # and leaves it unspecified when there never was one.
  defp rebase_attrs(%DevboxInstance{} = inst, attrs) do
    revision = attrs[:rebase_revision] && to_string(attrs[:rebase_revision])
    case enum(attrs[:rebase_state], "rebase_state_") do
      :in_progress -> %{rebase_state: :in_progress, rebase_revision: revision, rebase_error: nil}
      :succeeded -> succeeded_attrs(inst, revision)
      :failed -> %{rebase_state: :failed, rebase_revision: revision, rebase_error: blank(attrs[:rebase_message]) || "the update failed"}
      _ -> %{}
    end
  end

  # a repeated success is no new update
  defp succeeded_attrs(%DevboxInstance{rebase_state: :succeeded, rebase_revision: revision}, revision), do: %{}
  defp succeeded_attrs(_, revision),
    do: %{rebase_state: :succeeded, rebase_revision: revision, rebase_error: nil, last_rebased_at: DateTime.utc_now()}

  # clients show idleness and the busy reasons (an agent's background commands, clone progress), so a heartbeat
  # changing either is broadcast; a busy reason's moving `until` alone isn't
  defp notify_idle({:ok, new} = res, old) do
    if idle_changed?(old, new), do: Devboxes.notify(res, :update), else: res
  end
  defp notify_idle(res, _), do: res

  defp idle_changed?(%DevboxInstance{idle_state: old}, %DevboxInstance{idle_state: new}),
    do: idle_key(old) != idle_key(new)

  defp idle_key(%{idle: idle, idle_since: since, busy_reasons: reasons}),
    do: {idle, since && DateTime.to_unix(since, :microsecond), Enum.map(reasons || [], &Map.drop(&1, ["until", :until]))}
  defp idle_key(_), do: nil

  defp revoke_if_ended(%DevboxInstance{} = inst) do
    case DevboxInstance.terminal?(inst) do
      true -> Credentials.revoke(inst)
      false -> {:ok, inst}
    end
  end

  defp status_reason(%{error: %{message: msg}}) when is_binary(msg) and byte_size(msg) > 0, do: msg
  defp status_reason(%{message: msg}) when is_binary(msg) and byte_size(msg) > 0, do: msg
  defp status_reason(%{suspend_reason: reason}) when not is_nil(reason) do
    case enum_name(reason, "suspend_reason_") do
      nil -> nil
      r -> "suspended: #{String.replace(r, "_", " ")}"
    end
  end
  defp status_reason(_), do: nil

  @doc """
  `Ingest.ReportSnapshot`: marks a snapshot ready or failed, then prunes the workbench's oldest snapshots beyond
  its `maxSnapshots`.
  """
  @spec report_snapshot(map, Cluster.t) :: {:ok, DevboxSnapshot.t} | error
  def report_snapshot(%{snapshot_id: id} = attrs, %Cluster{id: cluster_id}) do
    snapshot = Devboxes.get_snapshot!(id) |> Repo.preload([:devbox])
    with %DevboxSnapshot{devbox: %Devbox{cluster_id: ^cluster_id}} <- snapshot,
         {:ok, snapshot} <- update_snapshot(snapshot, attrs) do
      _ = maybe_prune(snapshot)
      Devboxes.notify({:ok, snapshot}, :update)
    else
      %DevboxSnapshot{} -> {:error, "clusters can only report snapshots of their own devboxes"}
      err -> err
    end
  end

  defp update_snapshot(snapshot, attrs) do
    ref = attrs[:snapshot] || %{}
    status = case enum(attrs[:state], "snapshot_state_") do
      :succeeded -> :ready
      _ -> :failed
    end

    snapshot
    |> DevboxSnapshot.changeset(drop_nils(%{
      status: status,
      tag_ref: blank(Acp.get(ref, :tag) || Acp.get(ref, :tag_ref) || Acp.get(ref, :ref)),
      fidelity: enum(Acp.get(ref, :fidelity), "snapshot_fidelity_"),
      template_revision: snapshot_revision(Acp.get(ref, :template_revision)),
      size_bytes: attrs[:size_bytes],
      error: attrs[:error] && Acp.get(attrs[:error], :message)
    }))
    |> Ecto.Changeset.put_change(:repository_scope, blank(Acp.get(ref, :repository_scope)))
    |> Repo.update()
  end

  # The revision the snapshot was taken on, which the gateway reports: a suspended instance moved to a revision it
  # hasn't started on yet is still on the one before, not the one Console copied from the instance. 0 is unset.
  defp snapshot_revision(rev) when is_integer(rev) and rev > 0, do: to_string(rev)
  defp snapshot_revision(_), do: nil

  defp maybe_prune(%DevboxSnapshot{status: :ready, workbench_id: wid}), do: Devboxes.prune_snapshots(wid)
  defp maybe_prune(_), do: []

  @doc """
  `Ingest.UpsertInstanceIndex`: writes the thin index (sessions, interactions and instance aggregates) in one
  transaction.  Every row is applied only when its revision is newer than the stored one, and is locked only while
  it is checked and written; the instance row is locked last, for the aggregate.  AI-proxy usage cost deltas are
  charged to the workbench budget in the same transaction, and the changed rows are published on
  `devboxInstanceIndexDelta` (thread updates on `devboxThreadDelta`, and the instance on `devboxInstanceStatusDelta`
  when its thread counts, foreground state, agent connections or checkouts changed).
  """
  @spec upsert_instance_index(map, Cluster.t) :: {:ok, %{sessions_applied: integer, interactions_applied: integer}} | error
  def upsert_instance_index(%{instance_id: id} = attrs, %Cluster{} = cluster) do
    start_transaction()
    |> add_operation(:owned, fn _ -> owned(id, cluster) end)
    |> apply_index(id, attrs)
  end

  @doc """
  Applies the row the box answered a thread call with (CreateThread's) exactly as an index report carrying it
  would be: under the same row lock and revision check, with its usage charged to the budget, and published.  So
  the thread starts from the box's own foreground and queue rather than the schema's defaults until the box's next
  report, and a newer report already applied wins.  The row only ever applies to `thread`.
  """
  @spec apply_thread_row(DevboxInstanceSession.t, map | nil) :: {:ok, DevboxInstanceSession.t} | error
  def apply_thread_row(%DevboxInstanceSession{id: tid, instance_id: id} = thread, %{} = row) do
    start_transaction()
    |> apply_index(id, %{sessions: [Map.put(row, :thread_id, tid)]})
    |> when_ok(fn _ -> Repo.get(DevboxInstanceSession, tid) || thread end)
  end
  def apply_thread_row(thread, _), do: {:ok, thread}

  defp apply_index(xact, id, attrs) do
    xact
    |> add_operation(:sessions, fn _ -> upsert_rows(attrs[:sessions] || [], &upsert_session(id, &1)) end)
    |> add_operation(:interactions, fn _ -> upsert_rows(attrs[:interactions] || [], &upsert_interaction(id, &1)) end)
    |> add_operation(:turns, fn _ ->
      Enum.each(attrs[:prompt_results] || [], &settle_turn(id, &1))
      {:ok, :settled}
    end)
    |> add_operation(:budget, fn %{sessions: sessions} -> charge_budget(id, sessions) end)
    |> add_operation(:aggregate, fn _ -> apply_aggregate(id, attrs[:aggregate]) end)
    |> execute()
    |> case do
      {:ok, %{sessions: sessions, interactions: interactions, aggregate: aggregate}} ->
        {inst, changed} = aggregate || {nil, false}
        if changed, do: Devboxes.notify({:ok, inst}, :update)
        Enum.each(sessions, fn
          {%DevboxInstanceSession{imported: true}, _} -> :ok
          {session, prior} -> Tokens.record_delta(session.usage, prior, %{source: "devbox", agent: session.agent})
        end)
        sessions = Enum.map(sessions, &elem(&1, 0))
        Enum.each(sessions, &Live.notify(PubSub.DevboxThreadUpdated, &1))
        track_agent_auth(inst, attrs[:aggregate][:connections])
        if sessions != [] or interactions != [] or inst,
          do: publish_index(id, Map.merge(aggregate_changes(inst), %{sessions: sessions, interactions: interactions}))
        {:ok, %{sessions_applied: length(sessions), interactions_applied: length(interactions)}}
      err -> err
    end
  end

  # Ordinary devbox prompts have no matching AgentRun turn. The update also checks the
  # instance and thread binding so a gateway can only settle work for its own instance.
  defp settle_turn(instance_id, %{thread_id: thread, prompt_id: prompt} = result) do
    with {:ok, thread} <- Ecto.UUID.cast(thread),
         {:ok, prompt} <- Ecto.UUID.cast(prompt) do
      {state, error} = case result[:stop_reason] do
        "end_turn" -> {:successful, nil}
        "cancelled" -> {:cancelled, nil}
        reason -> {:failed, result[:error] || reason || "devbox turn ended without a stop reason"}
      end
      DevboxAgentRunTurn.settle(instance_id, thread, prompt, state, error)
    end
  end
  defp settle_turn(_, _), do: :ok

  defp upsert_rows(rows, fun) do
    Enum.reduce_while(rows, {:ok, []}, fn row, {:ok, acc} ->
      case fun.(row) do
        {:ok, nil} -> {:cont, {:ok, acc}}
        {:ok, applied} -> {:cont, {:ok, [applied | acc]}}
        err -> {:halt, err}
      end
    end)
    |> when_ok(&Enum.reverse/1)
  end

  defp aggregate_changes(%DevboxInstance{} = inst), do: %{revision: inst.index_revision, foreground_state: inst.foreground_state}
  defp aggregate_changes(_), do: %{}

  defp upsert_session(instance_id, attrs) do
    existing = find_session(instance_id, attrs, true)
    with {:ok, %DevboxInstanceSession{} = session} <- write_session(instance_id, existing, attrs),
         {:ok, _} <- adopt_children(session, existing),
      do: {:ok, {session, session_cost(existing)}}
  end

  defp write_session(instance_id, existing, attrs) do
    revision = attrs[:revision] || 0
    case existing do
      %DevboxInstanceSession{revision: rev} when is_integer(rev) and rev >= revision and revision > 0 -> {:ok, nil}
      _ ->
        attrs = session_attrs(attrs)
        (existing || %DevboxInstanceSession{instance_id: instance_id})
        |> DevboxInstanceSession.changeset(Map.merge(attrs, parent_link(instance_id, existing, attrs)))
        |> Repo.insert_or_update()
    end
  end

  # a subagent can be indexed before its parent: it links here when the parent is already known, otherwise the
  # parent adopts it when it first gets its ACP session id (`adopt_children/2`)
  defp parent_link(_, %DevboxInstanceSession{parent_id: pid}, _) when is_binary(pid), do: %{}
  defp parent_link(instance_id, _, %{parent_acp_session_id: acp}) when is_binary(acp) do
    case find_session(instance_id, %{session_id: acp}) do
      %DevboxInstanceSession{id: id} -> %{parent_id: id}
      _ -> %{}
    end
  end
  defp parent_link(_, _, _), do: %{}

  defp adopt_children(%DevboxInstanceSession{acp_session_id: acp}, %DevboxInstanceSession{acp_session_id: acp}), do: {:ok, 0}
  defp adopt_children(%DevboxInstanceSession{acp_session_id: acp} = session, _) when is_binary(acp) do
    DevboxInstanceSession.for_instance(session.instance_id)
    |> DevboxInstanceSession.orphans_of(acp)
    |> Repo.update_all(set: [parent_id: session.id])
    |> then(fn {n, _} -> {:ok, n} end)
  end
  defp adopt_children(_, _), do: {:ok, 0}

  defp find_session(instance_id, attrs, lock \\ false)
  defp find_session(instance_id, %{thread_id: tid}, lock) when is_binary(tid) and byte_size(tid) > 0 do
    case Repo.get(sessions(lock), tid) do
      %DevboxInstanceSession{instance_id: ^instance_id} = s -> s
      _ -> nil
    end
  end
  defp find_session(instance_id, %{session_id: sid}, lock) when is_binary(sid) and byte_size(sid) > 0 do
    sessions(lock)
    |> DevboxInstanceSession.for_instance(instance_id)
    |> DevboxInstanceSession.for_acp_id(sid)
    |> Repo.one()
  end
  defp find_session(_, _, _), do: nil

  defp sessions(true), do: DevboxInstanceSession.with_lock()
  defp sessions(false), do: DevboxInstanceSession

  defp session_attrs(attrs) do
    foreground = attrs[:foreground] || %{}
    usage = attrs[:usage]
    drop_nils(%{
      acp_session_id: blank(attrs[:session_id]),
      kind: enum(attrs[:kind], "session_kind_"),
      parent_acp_session_id: blank(attrs[:parent_session_id]),
      agent: enum(attrs[:agent], "agent_type_"),
      title: title(attrs[:title]),
      cwd: blank(attrs[:cwd]) |> relative_cwd(),
      worktree_repos: attrs[:worktree_repos],
      status: enum(attrs[:status], "thread_status_"),
      imported: attrs[:imported],
      last_activity_at: Acp.timestamp(attrs[:last_activity_at]),
      entity_count: attrs[:entity_count],
      foreground_state: enum(Acp.get(foreground, :state), "foreground_state_kind_"),
      stop_reason: blank(Acp.get(foreground, :stop_reason)),
      error: mapify(Acp.get(foreground, :error)),
      background_work: background_work(Acp.get(foreground, :background_work)),
      billing: usage && billing(Acp.get(usage, :billing)),
      revision: attrs[:revision],
      config_options: attrs[:config_options] && Enum.map(attrs[:config_options], &config_option/1),
      available_commands: attrs[:available_commands] && Enum.map(attrs[:available_commands], &command/1),
      queued_prompts: attrs[:queued_prompts] && Enum.map(attrs[:queued_prompts], &queued_prompt/1),
      parent_tool_call_id: blank(attrs[:parent_tool_call_id]),
      usage: usage && usage_attrs(usage)
    })
    |> clear_foreground(attrs[:foreground])
  end

  # a reported foreground replaces the last one whole, so a later turn without an error clears it
  defp clear_foreground(session, %{} = _foreground) do
    session
    |> Map.put_new(:error, nil)
    |> Map.put_new(:stop_reason, nil)
    |> Map.put_new(:background_work, nil)
  end
  defp clear_foreground(session, _), do: session

  @doc "Converts a daemon workspace path to the home or checkout name stored on a thread."
  @spec relative_cwd(binary | nil) :: binary | nil
  def relative_cwd(nil), do: nil
  def relative_cwd("~" <> _ = cwd), do: cwd
  def relative_cwd(cwd) do
    case Regex.run(~r{^/home/[^/]+(/[^/]+)?$}, cwd) do
      [_] -> "~"
      [_, repo] -> "~#{repo}"
      _ -> nil
    end
  end

  defp config_option(opt) do
    %{
      config_id: Acp.get(opt, :id) || Acp.get(opt, :config_id),
      name: Acp.get(opt, :name),
      description: Acp.get(opt, :description),
      category: Acp.get(opt, :category),
      type: Acp.get(opt, :type),
      current_value: Acp.get(opt, :current_value),
      options: Enum.map(Acp.get(opt, :options) || [], &Map.take(mapify(&1), ~w(value name description group)a))
    }
  end

  @doc false
  def queued_prompt(qp) do
    blocks = Acp.blocks(Acp.get(qp, :content))
    %{
      prompt_id: Acp.get(qp, :prompt_id),
      text: blocks |> Enum.filter(&(&1.type == :text)) |> Enum.map_join("\n\n", &(&1.text || "")),
      attachments: for(%{type: :resource_link} = b <- blocks, do: b.name || b.uri),
      queued_at: Acp.timestamp(Acp.get(qp, :queued_at))
    }
  end

  defp command(cmd) do
    input = Acp.get(cmd, :input) || %{}
    %{name: Acp.get(cmd, :name), description: Acp.get(cmd, :description), input_hint: Acp.get(input, :hint)}
  end

  defp usage_attrs(usage) do
    cost = Acp.get(usage, :cost) || %{}
    drop_nils(%{
      context_used: Acp.get(usage, :used),
      context_size: Acp.get(usage, :size),
      total_cost: Acp.get(cost, :amount),
      currency: blank(Acp.get(cost, :currency)),
      input_tokens: Acp.get(usage, :input_tokens),
      output_tokens: Acp.get(usage, :output_tokens),
      cached_tokens: Acp.get(usage, :cached_tokens),
      reasoning_tokens: Acp.get(usage, :reasoning_tokens),
      total_tokens: Acp.get(usage, :total_tokens)
    })
  end

  defp session_cost(%DevboxInstanceSession{usage: %{total_cost: c, total_tokens: t} = usage}) do
    Map.take(usage, ~w(input_tokens output_tokens cached_tokens reasoning_tokens)a)
    |> Map.merge(%{total_cost: c || 0, total_tokens: t || 0})
  end
  defp session_cost(_), do: %{total_cost: 0, total_tokens: 0}

  # console's own interactions share the table but never come from the box: one claiming their id is ignored, so a
  # box can't rewrite or answer them
  defp upsert_interaction(_, %{interaction_id: @console_interaction_prefix <> _}), do: {:ok, nil}
  defp upsert_interaction(instance_id, %{interaction_id: ext_id} = attrs) when is_binary(ext_id) and byte_size(ext_id) > 0 do
    DevboxInstanceInteraction.with_lock()
    |> Repo.get_by(instance_id: instance_id, external_id: ext_id)
    |> case do
      %DevboxInstanceInteraction{kind: :mcp_approval} -> {:ok, nil}
      existing -> write_interaction(existing, instance_id, attrs)
    end
  end
  defp upsert_interaction(_, _), do: {:ok, nil}

  defp write_interaction(existing, instance_id, attrs) do
    revision = attrs[:revision] || 0
    case existing do
      %DevboxInstanceInteraction{revision: rev} when is_integer(rev) and rev >= revision and revision > 0 -> {:ok, nil}
      # answered is final: an expired request answered late (see Threads.respond/3) stays answered when the box's
      # log replays its expiry, e.g. after a revert reset the revisions
      %DevboxInstanceInteraction{state: :answered} = answered ->
        case enum(attrs[:state], "interaction_state_") do
          state when state in ~w(expired cancelled)a -> {:ok, nil}
          _ -> write_new_interaction(answered, instance_id, attrs)
        end
      _ -> write_new_interaction(existing, instance_id, attrs)
    end
  end

  defp write_new_interaction(existing, instance_id, attrs) do
    (existing || %DevboxInstanceInteraction{instance_id: instance_id})
    |> DevboxInstanceInteraction.changeset(interaction_attrs(instance_id, attrs))
    |> Repo.insert_or_update()
  end

  defp interaction_attrs(instance_id, attrs) do
    permission = attrs[:permission] || %{}
    elicitation = attrs[:elicitation] || %{}
    answered_by = attrs[:answered_by] && Acp.get(attrs[:answered_by], :user_id)
    drop_nils(%{
      external_id: attrs[:interaction_id],
      session_id: interaction_session(instance_id, attrs),
      jsonrpc_id: blank(attrs[:jsonrpc_id]),
      tool_call_id: blank(attrs[:tool_call_id]),
      kind: interaction_kind(attrs[:kind]),
      state: enum(attrs[:state], "interaction_state_"),
      title: title(attrs[:title]),
      message: blank(Acp.get(elicitation, :message)),
      requested_schema: mapify(Acp.get(elicitation, :requested_schema)),
      url: blank(Acp.get(elicitation, :url)),
      options: Acp.get(permission, :options) && Enum.map(Acp.get(permission, :options), &permission_option/1),
      tool_call: mapify(Acp.get(permission, :tool_call)),
      response: mapify(attrs[:response]),
      answered_by_id: answered_by && Repo.get(User, answered_by) && answered_by,
      answered_by_policy: attrs[:answered_by] && blank(Acp.get(attrs[:answered_by], :policy)),
      answered_at: Acp.timestamp(attrs[:answered_at]),
      review: interaction_review(attrs[:review]),
      revision: attrs[:revision]
    })
  end

  defp interaction_review(nil), do: nil
  defp interaction_review(review) do
    %{
      verdict: blank(Acp.get(review, :verdict)),
      confidence: Acp.get(review, :confidence),
      risk: blank(Acp.get(review, :risk)),
      model: blank(Acp.get(review, :model)),
      escalation: blank(Acp.get(review, :escalation))
    }
  end

  defp permission_option(opt), do: %{option_id: Acp.get(opt, :option_id), name: Acp.get(opt, :name), kind: Acp.get(opt, :kind)}

  # an interaction's session is the one asking (a subagent's, for its requests); its thread is the top-level
  # thread that session belongs to, so it's only the fallback
  defp interaction_session(instance_id, attrs) do
    case find_session(instance_id, Map.delete(attrs, :thread_id)) || find_session(instance_id, attrs) do
      %DevboxInstanceSession{id: id} -> id
      _ -> nil
    end
  end

  defp interaction_kind(kind) do
    case enum(kind, "interaction_kind_") do
      :elicitation_form -> :form_elicitation
      :elicitation_url -> :url_elicitation
      k -> k
    end
  end

  defp apply_aggregate(instance_id, %{revision: rev} = agg) when is_integer(rev) do
    DevboxInstance.with_lock()
    |> Repo.get!(instance_id)
    |> write_aggregate(agg)
  end
  defp apply_aggregate(_, _), do: {:ok, nil}

  # the instance fields clients show; a change to any is broadcast on devboxInstanceStatusDelta
  @aggregate_fields ~w(foreground_state running_threads waiting_threads agent_connections checkouts)a

  defp write_aggregate(inst, %{revision: rev} = agg) do
    case rev > (inst.index_revision || 0) do
      true ->
        cs = DevboxInstance.changeset(inst, drop_nils(%{
          index_revision: rev,
          foreground_state: enum(agg[:foreground], "foreground_state_kind_"),
          running_threads: agg[:running_threads],
          waiting_threads: agg[:waiting_threads],
          last_activity_at: DateTime.utc_now(),
          agent_connections: agg[:connections] && Enum.map(agg[:connections], &connection/1),
          checkouts: agg[:checkouts] && Enum.map(agg[:checkouts], &mapify/1)
        }))
        changed = Enum.any?(@aggregate_fields, &Ecto.Changeset.changed?(cs, &1))
        with {:ok, inst} <- Repo.update(cs),
          do: {:ok, {inst, changed}}
      false -> {:ok, nil}
    end
  end

  defp track_agent_auth(%DevboxInstance{} = inst, [_ | _] = conns) do
    Enum.each(conns, fn conn ->
      agent = enum(Acp.get(conn, :agent), "agent_type_")
      case {auth_failed?(Acp.get(conn, :error)), Acp.get(conn, :state)} do
        {true, _} -> AgentCredentials.record_auth_failure(inst, agent)
        {false, "running"} -> AgentCredentials.record_auth_success(inst, agent)
        _ -> :ok
      end
    end)
    inst
  end
  defp track_agent_auth(inst, _), do: inst

  defp auth_failed?(%{} = err) do
    case Acp.get(err, :detail) do
      %{} = detail -> enum(Acp.get(detail, :reason), "error_reason_") == :agent_auth_failed
      _ -> false
    end
  end
  defp auth_failed?(_), do: false

  defp connection(conn) do
    %{
      agent: enum(Acp.get(conn, :agent), "agent_type_"),
      protocol_version: Acp.get(conn, :protocol_version),
      adapter_name: Acp.get(conn, :adapter_name),
      adapter_version: Acp.get(conn, :adapter_version),
      capabilities: mapify(Acp.get(conn, :capabilities)),
      billing: billing(Acp.get(conn, :billing))
    }
  end

  defp billing(mode) do
    case enum(mode, "billing_mode_") do
      nil -> nil
      mode -> to_string(mode)
    end
  end

  defp charge_budget(instance_id, sessions) do
    usage = Enum.reduce(sessions, %{total_cost: 0.0, total_tokens: 0}, fn
      {%DevboxInstanceSession{billing: mode}, _}, acc when mode in ["subscription", "api_key"] -> acc
      {%DevboxInstanceSession{usage: %{} = usage}, prior}, acc ->
        %{
          total_cost: acc.total_cost + max((usage.total_cost || 0) - prior.total_cost, 0),
          total_tokens: acc.total_tokens + max((usage.total_tokens || 0) - prior.total_tokens, 0)
        }
      _, acc -> acc
    end)

    case usage do
      %{total_cost: c, total_tokens: t} when c > 0 or t > 0 ->
        %DevboxInstance{workbench_id: wid} = Repo.get!(DevboxInstance, instance_id)
        Workbenches.update_budget(wid, usage)
      _ -> {:ok, nil}
    end
  end

  @doc """
  Publishes a changed index row on `devboxInstanceIndexDelta`: `changes` holds the `DevboxInstance.IndexDelta`
  fields that changed (sessions, interactions, or the aggregate's revision and foreground state).
  """
  @spec publish_index(binary, map) :: :ok
  def publish_index(instance_id, changes) when is_binary(instance_id) do
    Live.notify(PubSub.DevboxInstanceIndexUpdated, struct(DevboxInstance.IndexDelta, Map.put(changes, :instance_id, instance_id)))
    :ok
  end

  @doc """
  `Ingest.PushInstanceDeltas`: wraps each live delta in a `DevboxInstance.Delta` and broadcasts it on
  `devbox_instances:<id>:deltas`, in the order given per instance.  Publishing runs on a `DeltaPublisher` worker,
  so the call returns before subscribers get the deltas.  Delivery across nodes isn't ordered, so clients reorder
  each session's deltas by `seq`.  Nothing is stored.  Deltas for instances outside the cluster are dropped.
  """
  @spec publish_instance_deltas([map], Cluster.t) :: :ok
  def publish_instance_deltas(deltas, %Cluster{} = cluster) do
    source = self()
    deltas
    |> Enum.group_by(& &1.instance_id)
    |> Enum.each(fn {id, deltas} ->
      case owned(id, cluster) do
        {:ok, _} ->
          DeltaPublisher.publish(id, deltas, &publish_delta(&1, cluster, source),
                                 &publish_delta(%{instance_id: id, session_id: &1, op: :resync}, cluster, source))
        _ -> Logger.info("dropping #{length(deltas)} devbox deltas for instance #{id} not owned by cluster #{cluster.id}")
      end
    end)
  end

  # `source` is the process the event comes from: the ingest call's, even when this runs on a `DeltaPublisher` worker
  defp publish_delta(delta, cluster, source) do
    %{
      instance_id: delta.instance_id,
      session_id: blank(delta[:session_id]),
      thread_id: blank(delta[:thread_id]),
      entity_type: delta[:entity_type] && Acp.entity_type(delta[:entity_type]),
      entity_id: blank(delta[:entity_id]),
      position: delta[:position],
      op: enum(delta[:op], "delta_op_") || :patch,
      state_kind: blank(delta[:state_kind]),
      payload: Acp.as_map(Acp.decode(delta[:payload_json] || delta[:payload])),
      entity: Acp.entity(delta[:entity]),
      offset: delta[:offset],
      seq: delta[:seq],
      stream: blank(delta[:stream]),
      emitted_at: Acp.timestamp(delta[:emitted_at])
    }
    |> DevboxInstance.Delta.new(cluster)
    |> then(fn delta ->
      Console.PubSub.Consumers.Rtc.handle_event(%PubSub.DevboxInstanceDeltaCreated{item: delta})
      handle_notify(PubSub.DevboxInstanceDeltaCreated, delta, source_pid: source)
    end)
  end

  @doc """
  `Ingest.GetInstanceCredentials`: mints the requested instance-scoped credentials.
  """
  @spec get_instance_credentials(binary, [map], Cluster.t) :: {:ok, [Credentials.credential]} | error
  def get_instance_credentials(instance_id, selectors, %Cluster{} = cluster) do
    with {:ok, _} <- owned(instance_id, cluster),
         :ok <- Clusters.agents_allowed(cluster) do
      Devboxes.get_instance!(instance_id)
      |> Credentials.instance_credentials(Enum.map(selectors, &selector/1))
    end
  end

  @doc """
  `Ingest.GetInstanceCredentials` with a `devbox_id`: the scm credentials of the devbox's golden boot.
  """
  @spec get_devbox_credentials(binary, [map], Cluster.t) :: {:ok, [Credentials.credential]} | error
  def get_devbox_credentials(devbox_id, selectors, %Cluster{id: cluster_id}) do
    with {:ok, id} <- Ecto.UUID.cast(devbox_id) |> ok_or(:not_found),
         %Devbox{cluster_id: ^cluster_id} = devbox <- Devboxes.get_devbox(id),
         :ok <- Clusters.agents_allowed(cluster_id) do
      Credentials.devbox_credentials(devbox, Enum.map(selectors, &selector/1))
    else
      %Devbox{} -> {:error, "clusters can only get credentials of their own devboxes"}
      nil -> {:error, :not_found}
      err -> err
    end
  end

  defp ok_or(:error, err), do: {:error, err}
  defp ok_or(ok, _), do: ok

  @credential_kinds Map.new(~w(scm ai_proxy console oidc claude_oauth codex gemini_api_key)a, & {to_string(&1), &1})

  defp selector(%{kind: kind} = sel) do
    name = kind |> to_string() |> String.downcase() |> String.replace_prefix("credential_kind_", "")
    %{sel | kind: Map.get(@credential_kinds, name)}
  end

  @doc """
  `Ingest.UpdateAgentCredential`: the refresh lease holder writes back a Codex bundle it refreshed, compare-and-swap
  on the credential's version.
  """
  @spec update_agent_credential(map, Cluster.t) :: {:ok, %{applied: boolean, current: map}} | error
  def update_agent_credential(%{instance_id: id} = attrs, %Cluster{} = cluster) do
    with {:ok, _} <- owned(id, cluster),
         {:ok, inst} <- Devboxes.ensure_live(Devboxes.get_instance!(id)),
         {:ok, _} <- Devboxes.AgentRuns.gateway_binding(inst) do
      AgentCredentials.update(inst, %{
        credential_id: attrs[:credential_id],
        expected_version: attrs[:expected_version],
        bundle_json: attrs[:bundle_json],
        refreshed_at: Acp.timestamp(attrs[:refreshed_at])
      })
    end
  end

  @doc """
  `Ingest.DevboxPullRequest`: creates a pull request for the devbox MCP's `create_pull_request` tool, attributed to
  the instance, the thread (if any) and, for subagents, the subagent session in its metadata.
  """
  @spec devbox_pull_request(map, binary, binary | nil, Cluster.t) :: {:ok, PullRequest.t} | error
  def devbox_pull_request(attrs, instance_id, thread_id, %Cluster{} = cluster) do
    with {:ok, _} <- owned(instance_id, cluster),
         {:ok, inst} <- Devboxes.ensure_live(Devboxes.get_instance!(instance_id) |> Repo.preload([:devbox])),
         {:ok, thread} <- pr_thread(inst, thread_id),
         %{repository: _, title: _, head_branch: _, base_branch: _} = pr <- attrs[:attributes] || attrs do
      extra = %{
        source: :mcp,
        metadata: %{
          subagent_session_id: blank(attrs[:subagent_session_id]),
          tool_call_id: blank(attrs[:tool_call_id]),
          position: attrs[:position]
        }
      }
      detached(fn -> create_devbox_pr(inst, thread, pr, extra) end)
    else
      %{} -> {:error, "pull request attributes require a repository, title, head and base branch"}
      err -> err
    end
  end

  # Opening a pull request is two steps, the scm then our record, and a caller dropping in between (the gateway's MCP
  # client disconnecting cancels its grpc call, which kills this handler) used to leave a pull request we never
  # recorded.  So they run in a task the caller can't take down, which records the pull request whether or not anyone
  # is still waiting.  A caller retrying after losing the answer adopts the open pull request for its branch.
  @pr_timeout :timer.minutes(2)

  defp detached(fun) do
    caller = self()
    task = Task.Supervisor.async_nolink(Console.Devboxes.TaskSupervisor, fn ->
      Console.Services.Base.put_event_source(caller)
      fun.()
    end)
    case Task.yield(task, @pr_timeout) do
      {:ok, res} -> res
      {:exit, reason} -> {:error, "failed to open the pull request: #{inspect(reason)}"}
      nil -> {:error, "still opening the pull request, list the instance's pull requests shortly to see it"}
    end
  end

  @doc """
  `Ingest.ListDevboxPullRequests`: the pull requests of an instance, or with a `url`, that pull request if it belongs
  to the instance's devbox, however it was opened.
  """
  @spec list_devbox_pull_requests(binary, binary | nil, Cluster.t) :: {:ok, [PullRequest.t]} | error
  def list_devbox_pull_requests(instance_id, url, %Cluster{} = cluster) do
    with {:ok, _} <- owned(instance_id, cluster),
         inst = Devboxes.get_instance!(instance_id),
         {:ok, run} <- Devboxes.AgentRuns.gateway_binding(inst) do
      case {run, blank(url)} do
        {%AgentRun{id: id}, nil} ->
          PullRequest.for_agent_run(id) |> PullRequest.ordered(asc: :inserted_at) |> Repo.all()
        {%AgentRun{followup_pr_url: url, status: status}, url} when is_binary(url) and status in [:running, :babysitting, :pending_approval] ->
          # The designated PR can live entirely in the SCM. Answer the gateway's exact-URL read check.
          [%PullRequest{url: url}]
        {%AgentRun{id: id}, url} ->
          List.wrap(Repo.get_by(PullRequest, url: url, agent_run_id: id))
        {nil, nil} ->
          PullRequest.for_devbox_instance(inst.id)
          |> PullRequest.ordered(asc: :inserted_at)
          |> Repo.all()
        {nil, url} -> List.wrap(Repo.get_by(PullRequest, url: url, devbox_id: inst.devbox_id))
      end
      |> ok()
    end
  end

  @doc """
  Opens a pull request for a devbox instance's branch through the repository's SCM connection, attributed to the
  instance and thread.  `extra` holds the record's `source` and any `metadata`.
  """
  @spec create_devbox_pr(DevboxInstance.t, DevboxInstanceSession.t | nil, map, map) :: {:ok, PullRequest.t} | error
  def create_devbox_pr(%DevboxInstance{} = inst, thread, %{repository: repo, title: title, head_branch: head, base_branch: base} = pr, extra) do
    inst = Repo.preload(inst, [:devbox])
    with true <- Devbox.allowed_repository?(inst.devbox, repo) || {:error, "repository #{repo} is not allowed on this devbox"},
         {:ok, run} <- Devboxes.PullRequests.managed_run(inst, thread, nil, extra[:source]),
         {:ok, run} <- Devboxes.PullRequests.validate_target(run, pr),
         %ScmConnection{} = conn <- Credentials.scm_connection(inst.devbox, repo),
         {:ok, conn} <- backfill_token(conn),
         conn = %{conn | commit_shas: commit_shas(pr[:commit_shas])},
         {:ok, pr_info} <- Dispatcher.pr(conn, title, pr[:body] || "", to_http(conn, repo), base, head,
                                         draft: !!pr[:draft], labels: pr[:labels] || [], adopt_existing: true) do
      attrs =
        pr_info
        |> Map.merge(attribution(inst, thread, run))
        |> Map.merge(drop_nils(%{labels: blank_list(pr[:labels]), difficulty: difficulty(pr[:difficulty])}))
        |> Map.merge(%{
          source: extra[:source],
          metadata: drop_nils(Map.merge(extra[:metadata] || %{}, %{related_urls: pr[:related_urls]}))
        })

      record_devbox_pr(attrs, true)
      |> when_ok(& &1.pull_request)
    else
      nil -> {:error, "no scm connection found for this repository"}
      err -> err
    end
  end

  defp commit_shas(shas) when is_list(shas),
    do: Map.new(Enum.filter(shas, & &1[:branch] && &1[:sha]), & {&1.branch, &1.sha})
  defp commit_shas(_), do: %{}

  defp difficulty(%{change_type: type} = d) when is_binary(type) do
    case Ecto.Type.cast(PullRequest.ChangeType, String.downcase(type)) do
      {:ok, type} -> %{type: type, lines: d[:lines] || 0}
      _ -> nil
    end
  end
  defp difficulty(_), do: nil

  defp blank_list([_ | _] = l), do: l
  defp blank_list(_), do: nil

  defp pr_thread(_, empty) when empty in [nil, ""], do: {:ok, nil}
  defp pr_thread(%DevboxInstance{id: id}, thread_id) do
    with {:ok, tid} <- Ecto.UUID.cast(thread_id),
         %DevboxInstanceSession{instance_id: ^id} = thread <- Repo.get(DevboxInstanceSession, tid) do
      parent_thread(thread)
    else
      _ -> {:error, "thread #{thread_id} does not belong to this instance"}
    end
  end

  defp parent_thread(thread, seen \\ MapSet.new())
  defp parent_thread(%DevboxInstanceSession{id: id, instance_id: iid, kind: :subagent, parent_id: pid}, seen) when is_binary(pid) do
    with false <- MapSet.member?(seen, id),
         %DevboxInstanceSession{instance_id: ^iid} = parent <- Repo.get(DevboxInstanceSession, pid),
      do: parent_thread(parent, MapSet.put(seen, id)),
      else: (_ -> {:error, "invalid parent thread"})
  end
  defp parent_thread(thread, _), do: {:ok, thread}

  defp attribution(%DevboxInstance{} = inst, thread, nil) do
    %{
      devbox_id: inst.devbox_id,
      devbox_instance_id: inst.id,
      devbox_instance_session_id: thread && thread.id,
      workbench_id: inst.workbench_id
    }
  end
  defp attribution(inst, thread, run) do
    run = Repo.preload(run, :workbench_job)
    attribution(inst, thread, nil)
    |> Map.merge(%{agent_run_id: run.id, devbox_instance_session_id: run.devbox_instance_session_id,
                   workbench_job_id: run.workbench_job && run.workbench_job.id, flow_id: run.flow_id, session_id: run.session_id})
  end

  @doc """
  `Ingest.ReportPullRequest`: records a pull request observed at egress (the backstop for PRs the agent created
  without the devbox MCP).  A no-op if a record for the URL already exists.
  """
  @spec report_observed_pull_request(map, Cluster.t) :: {:ok, %{pull_request: PullRequest.t, created: boolean}} | error
  def report_observed_pull_request(%{instance_id: id, url: url} = attrs, %Cluster{} = cluster) do
    with {:ok, _} <- owned(id, cluster),
         inst = Devboxes.get_instance!(id),
         {:ok, run} <- Devboxes.AgentRuns.gateway_binding(inst) do
      case Repo.get_by(PullRequest, url: url) do
        %PullRequest{devbox_instance_id: ^id} = pr -> {:ok, %{pull_request: pr, created: false}}
        %PullRequest{} -> {:error, "pull request already belongs to another source"}
        nil ->
          attribution(inst, nil, observed_run(run, url, attrs))
            |> Map.merge(drop_nils(%{
              url: url,
              title: observed_title(attrs),
              ref: blank(attrs[:head_branch]),
              source: :egress,
              metadata: drop_nils(%{
                provider: blank(attrs[:provider]),
                repository: blank(attrs[:repository]),
                number: attrs[:number],
                base_branch: blank(attrs[:base_branch]),
                actor_id: blank(attrs[:actor_id])
              })
            }))
          |> record_devbox_pr(false)
      end
    end
  end

  defp observed_run(nil, _, _), do: nil
  defp observed_run(run, url, attrs) do
    repo = Console.Deployments.Pr.Git.repository_key(run.repository)
    if String.starts_with?(Console.Deployments.Pr.Git.repository_key(url), repo <> "/") &&
        Devboxes.PullRequests.push_branch(run) == attrs[:head_branch], do: run
  end

  # The webhook or egress observer can win the URL race. Lock the row so two
  # instances cannot both claim an unattributed webhook record.
  defp record_devbox_pr(%{url: url, devbox_instance_id: iid} = attrs, fresh) do
    id = Ecto.UUID.generate()
    run_id = attrs[:agent_run_id]
    cs = PullRequest.changeset(%PullRequest{id: id, fresh: fresh}, attrs)
    Repo.transact(fn ->
      with {:ok, _} <- Repo.insert(cs, on_conflict: :nothing, conflict_target: :url) do
        case Repo.get_by!(PullRequest.with_lock(), url: url) do
          %PullRequest{id: ^id} = pr -> {:ok, {:created, %{pr | fresh: fresh}}}
          %PullRequest{source: nil, devbox_id: nil, devbox_instance_id: nil, agent_run_id: nil} = pr when fresh ->
            adopt_pr(pr, attrs)
          %PullRequest{devbox_instance_id: ^iid, source: :egress, agent_run_id: owner} = pr when fresh and owner in [nil, run_id] ->
            adopt_pr(pr, attrs)
          %PullRequest{devbox_instance_id: ^iid, agent_run_id: ^run_id} = pr -> {:ok, {:existing, pr}}
          _ -> {:error, "pull request already belongs to another source"}
        end
      end
    end)
    |> when_ok(&recorded_pr/1)
  end

  defp adopt_pr(pr, attrs) do
    metadata = Map.new(attrs.metadata, fn {key, value} -> {to_string(key), value} end)
    attrs = Map.put(drop_nils(attrs), :metadata, Map.merge(pr.metadata || %{}, metadata))
    pr
    |> PullRequest.changeset(attrs)
    |> Repo.update()
    |> when_ok(&{:adopted, &1})
  end

  defp observed_title(%{number: n, repository: repo}) when is_integer(n) and n > 0, do: "#{repo || "pull request"} ##{n}"
  defp observed_title(%{url: url}), do: url

  defp recorded_pr({:existing, pr}), do: %{pull_request: pr, created: false}
  defp recorded_pr({action, pr}) do
    # An adopted PR was already announced. Mark the update fresh for the review link.
    case action do
      :created -> handle_notify(PubSub.PullRequestCreated, pr)
      :adopted -> handle_notify(PubSub.PullRequestUpdated, %{pr | fresh: true})
    end
    publish_delta(%{
      instance_id: pr.devbox_instance_id,
      thread_id: pr.devbox_instance_session_id,
      op: :pull_request,
      payload: %{"id" => pr.id, "url" => pr.url, "title" => pr.title, "source" => to_string(pr.source)}
    }, nil, nil)
    %{pull_request: pr, created: action == :created}
  end

  @doc """
  Checks an instance belongs to a cluster (cached, an instance's box never changes).
  """
  @spec owned(binary, Cluster.t) :: {:ok, binary} | error
  def owned(instance_id, %Cluster{id: cluster_id}) do
    case instance_cluster_id(instance_id) do
      ^cluster_id -> {:ok, instance_id}
      _ -> {:error, "clusters can only report on instances of their own devboxes"}
    end
  end

  @decorate cacheable(
              cache: @multilevel_adapter,
              key: {:devbox_instance_cluster, instance_id},
              opts: [ttl: :timer.hours(1)],
              match: &is_binary/1
            )
  defp instance_cluster_id(instance_id) do
    case Ecto.UUID.cast(instance_id) do
      {:ok, id} -> Repo.one(DevboxInstance.cluster_id(id))
      _ -> nil
    end
  end

  @doc """
  Normalizes a plain or proto enum atom (`:INSTANCE_STATUS_RUNNING`) to a plain atom (`:running`).  Unspecified
  values become nil.
  """
  @spec enum(term, binary) :: atom | nil
  def enum(nil, _), do: nil
  def enum(val, prefix) when is_atom(val), do: enum(Atom.to_string(val), prefix)
  def enum(val, prefix) when is_binary(val) do
    case val |> String.downcase() |> String.replace_prefix(prefix, "") do
      v when v in ["", "unspecified"] -> nil
      v -> String.to_existing_atom(v)
    end
  rescue
    ArgumentError -> nil
  end
  def enum(_, _), do: nil

  # an enum's name without its prefix, kept as a string: `enum/2` drops values whose atom doesn't exist yet
  defp enum_name(val, prefix) when is_atom(val) and not is_nil(val), do: enum_name(Atom.to_string(val), prefix)
  defp enum_name(val, prefix) when is_binary(val) do
    case val |> String.downcase() |> String.replace_prefix(prefix, "") do
      v when v in ["", "unspecified"] -> nil
      v -> v
    end
  end
  defp enum_name(_, _), do: nil

  # every field is set, nil included, so a report replaces the previous idle state rather than merging into it
  defp idle_state(idle) do
    %{
      idle: Acp.get(idle, :idle) == true,
      idle_since: Acp.timestamp(Acp.get(idle, :idle_since)),
      suspends_at: Acp.timestamp(Acp.get(idle, :suspend_at)),
      busy_reasons: Enum.map(Acp.get(idle, :busy_reasons) || [], &busy_reason/1),
      message: Acp.get(idle, :message),
      evaluated_at: Acp.timestamp(Acp.get(idle, :evaluated_at))
    }
  end

  defp busy_reason(reason) do
    drop_nils(%{
      "kind" => enum_name(Acp.get(reason, :kind), "busy_reason_kind_"),
      "detail" => blank(Acp.get(reason, :detail)),
      "until" => Acp.timestamp(Acp.get(reason, :until)),
      "thread_id" => blank(Acp.get(reason, :thread_id)),
      "terminal_id" => blank(Acp.get(reason, :terminal_id)),
      "tool_call_id" => blank(Acp.get(reason, :tool_call_id))
    })
  end

  defp mapify(%DateTime{} = dt), do: dt
  defp mapify(%_{} = struct), do: Map.from_struct(struct) |> Map.delete(:__unknown_fields__) |> mapify()
  defp mapify(%{} = map), do: Map.new(map, fn {k, v} -> {k, mapify(v)} end)
  defp mapify(l) when is_list(l), do: Enum.map(l, &mapify/1)
  defp mapify(v), do: v

  # stored as nil when there's none, so "has background work" is a null check (DevboxInstanceSession.stage/1)
  defp background_work(work) when work in [nil, false, "", [], %{}], do: nil
  defp background_work(work), do: wrap(work)

  defp wrap(nil), do: nil
  defp wrap(%{} = m), do: mapify(m)
  defp wrap(v), do: %{"value" => v}

  defp blank(""), do: nil
  defp blank(v), do: v

  # varchar(255) counts codepoints, which can outnumber the graphemes String.slice counts
  defp title(v) when is_binary(v) and v != "", do: v |> String.codepoints() |> Enum.take(255) |> Enum.join()
  defp title(_), do: nil

  defp drop_nils(map), do: Map.reject(map, fn {_, v} -> is_nil(v) end)
end
