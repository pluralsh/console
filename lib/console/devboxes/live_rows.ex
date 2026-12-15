defmodule Console.Devboxes.LiveRows do
  @moduledoc """
  Publishes devbox instance, thread and index changes to GraphQL subscribers, in order per instance and always as the
  row stands now.

  A client takes the last payload it gets for a row as the row, and nothing corrects it until the row changes again.
  So these can't go through the generic `Console.PubSub.Consumers.Rtc`, which runs every event in its own task: a burst
  of changes to one row (worktree progress during setup, a turn ending as the next one starts) could reach clients
  out of order and leave the stale one shown, as a box stuck preparing worktrees or a running thread listed as
  completed, until a refresh.

  Instead each instance's changes run on its `Console.Devboxes.DeltaPublisher`, in the order they were broadcast, and
  each re-reads its rows before publishing, so the last publish for a row carries what was committed last, even when
  two writers committed in one order and broadcast in the other.
  """
  alias Console.Repo
  alias Console.PubSub
  alias Console.PubSub.Consumers.Rtc
  alias Console.Devboxes.DeltaPublisher
  alias Console.Schema.{DevboxInstance, DevboxInstanceSession, DevboxInstanceInteraction}

  @events [
    PubSub.DevboxInstanceCreated,
    PubSub.DevboxInstanceUpdated,
    PubSub.DevboxInstanceEnded,
    PubSub.DevboxThreadUpdated,
    PubSub.DevboxInstanceIndexUpdated
  ]

  @doc "The events published here rather than by `Console.PubSub.Consumers.Rtc`."
  defmacro events(), do: @events

  @doc """
  Hands a batch of broadcast events to their instances' publishers, in order.  A row changed more than once in the
  batch is published once, at its last change: it's re-read anyway.
  """
  @spec publish([struct]) :: :ok
  def publish(events) do
    events
    |> latest_changes()
    |> Enum.each(fn event ->
      case instance_id(event) do
        id when is_binary(id) -> DeltaPublisher.publish(id, [event], &deliver/1, fn _ -> :ok end)
        _ -> deliver(event)
      end
    end)
  end

  @doc "Publishes an event with its rows as they stand now."
  @spec deliver(struct) :: any
  def deliver(%{item: item} = event), do: Rtc.handle_event(%{event | item: latest(item)})

  defp latest_changes(events) do
    events
    |> Enum.reverse()
    |> Enum.reduce({[], MapSet.new()}, fn event, {acc, seen} ->
      case row_key(event) do
        nil -> {[event | acc], seen}
        key -> if MapSet.member?(seen, key), do: {acc, seen}, else: {[event | acc], MapSet.put(seen, key)}
      end
    end)
    |> elem(0)
  end

  defp row_key(%PubSub.DevboxInstanceIndexUpdated{}), do: nil
  defp row_key(%mod{item: %{id: id}}) when is_binary(id), do: {mod, id}
  defp row_key(_), do: nil

  defp instance_id(%{item: %DevboxInstance{id: id}}), do: id
  defp instance_id(%{item: %DevboxInstanceSession{instance_id: id}}), do: id
  defp instance_id(%{item: %DevboxInstance.IndexDelta{instance_id: id}}), do: id
  defp instance_id(_), do: nil

  defp latest(%DevboxInstance.IndexDelta{} = delta) do
    %{delta |
      sessions: reload_all(delta.sessions, DevboxInstanceSession.with_ids(ids(delta.sessions))),
      interactions: reload_all(delta.interactions, DevboxInstanceInteraction.with_ids(ids(delta.interactions)))
    }
    |> latest_aggregate()
  end
  defp latest(%mod{id: id} = row) when mod in [DevboxInstance, DevboxInstanceSession] do
    case Repo.get(mod, id) do
      %^mod{} = fresh -> Repo.preload(fresh, loaded(row))
      nil -> row
    end
  end
  defp latest(item), do: item

  # the aggregate fields are set only when the instance's aggregate changed
  defp latest_aggregate(%DevboxInstance.IndexDelta{revision: nil} = delta), do: delta
  defp latest_aggregate(%DevboxInstance.IndexDelta{instance_id: id} = delta) do
    case Repo.get(DevboxInstance, id) do
      %DevboxInstance{} = inst -> %{delta | revision: inst.index_revision, foreground_state: inst.foreground_state}
      nil -> delta
    end
  end

  defp reload_all([], _), do: []
  defp reload_all(rows, query) do
    by_id = Repo.all(query) |> Map.new(& {&1.id, &1})
    Enum.map(rows, fn row -> Map.get(by_id, row.id, row) end)
  end

  defp ids(rows), do: Enum.map(rows, & &1.id)

  defp loaded(%mod{} = row),
    do: Enum.filter(mod.__schema__(:associations), &Ecto.assoc_loaded?(Map.get(row, &1)))
end
