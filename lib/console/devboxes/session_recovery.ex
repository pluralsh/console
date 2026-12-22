defmodule Console.Devboxes.SessionRecovery do
  @moduledoc """
  Only a complete inventory after a revert establishes that a thread is missing. The normal index
  stream is incremental, and can even be silent when the restored home is empty.
  """
  alias Console.Repo
  alias Console.Devboxes.{Control, Ingest, Threads}
  alias Console.Schema.{DevboxInstance, DevboxInstanceSession}

  # Run after the status transaction. A reset can arrive either suspended or already running.
  def schedule(old, {change, %DevboxInstance{status: :running, managed_run_id: nil} = inst}, reset)
      when change in [:changed, :unchanged] and (old.status != :running or not is_nil(reset)) do
    if Repo.exists?(DevboxInstanceSession.recovering(inst.id)) do
      Task.Supervisor.start_child(Console.Devboxes.TaskSupervisor, fn -> retry(inst, [1, 3, 10, 30, 60]) end)
    end
  end
  def schedule(_, _, _), do: :ok

  # A long hydration or a Console restart can outlive the immediate retries.
  def sweep() do
    instances = Repo.all(DevboxInstance.with_pending_recovery())
    Task.Supervisor.async_stream_nolink(Console.Devboxes.TaskSupervisor, instances, &reconcile/1,
      max_concurrency: 4, timeout: :timer.minutes(1), on_timeout: :kill_task)
    |> Stream.run()
  end

  defp retry(inst, delays) do
    case {reconcile(inst), delays} do
      {:defer, [seconds | rest]} ->
        Process.sleep(:timer.seconds(seconds))
        retry(inst, rest)
      _ -> :ok
    end
  end

  def reconcile(%DevboxInstance{id: id, status: :running, managed_run_id: nil} = inst) do
    with [first] <- DevboxInstanceSession.recovering(id) |> DevboxInstanceSession.with_limit(1) |> Repo.all(),
         %{"token" => token} <- first.recovery,
         {:ok, rows} when is_list(rows) <- Control.session_inventory(inst),
         true <- Enum.all?(rows, &valid_row?/1) do
      ids = for %{kind: :SESSION_KIND_THREAD, thread_id: tid} <- rows, into: MapSet.new(), do: tid
      apply_inventory(inst, token, ids)
    else
      [] -> :ok
      _ -> :defer
    end
  end
  def reconcile(_), do: :ok

  defp valid_row?(%{kind: :SESSION_KIND_SUBAGENT}), do: true
  defp valid_row?(%{kind: :SESSION_KIND_THREAD, thread_id: id}) when is_binary(id) and id != "", do: true
  defp valid_row?(_), do: false

  # No locks during the RPC. Like index upserts, lock threads before the instance. A new reset
  # changes the token and a concurrent positive upsert clears it, even at revision zero.
  defp apply_inventory(%DevboxInstance{id: id, awake_since: since, actor_ref: actor}, token, ids) do
    Repo.transact(fn ->
      pending = DevboxInstanceSession.recovering(id) |> DevboxInstanceSession.with_lock() |> Repo.all()
      case Repo.get(DevboxInstance.for_reconciliation(), id) do
        nil -> {:error, :defer}
        %DevboxInstance{status: :running, awake_since: ^since, actor_ref: ^actor} ->
          changed = for %{recovery: %{"token" => ^token} = recovery} = row <- pending do
            state = case MapSet.member?(ids, row.id) do
              true -> nil
              false -> %{"missing" => true, "queue" => recovery["queue"]}
            end
            DevboxInstanceSession.changeset(row, %{recovery: state}) |> Repo.update!()
          end
          {:ok, changed}
        _ -> {:ok, []}
      end
    end)
    |> case do
      {:ok, []} -> :ok
      {:ok, rows} ->
        Enum.each(rows, &Threads.notify({:ok, &1}, :update))
        Ingest.publish_index(id, %{sessions: rows})
      _ -> :defer
    end
  end
end
