defmodule Console.Devboxes.LiveRows do
  @moduledoc """
  Publishes devbox instance, thread and index changes to GraphQL subscribers, in order per instance and always as the
  row stands now.

  A client takes the last payload it gets for a row as the row, and nothing corrects it until the row changes again.
  So these can't go through the generic `Console.PubSub.Consumers.Rtc`, which runs every event in its own task: a burst
  of changes to one row (worktree progress during setup, a turn ending as the next one starts) could reach clients
  out of order and leave the stale one shown, as a box stuck preparing worktrees or a running thread listed as
  completed, until a refresh.

  Instead each instance's changed rows go to its `Console.Devboxes.DeltaPublisher` (`publish_rows/3`), which
  publishes them after everything queued before and coalesces a row changed again before it got to it, never dropping
  one.  Each publish re-reads its rows, so the last publish for a row carries what was committed last, even when two
  writers committed in one order and broadcast in the other.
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

  @doc "Hands a batch of broadcast events to their instances' publishers."
  @spec publish([struct]) :: :ok
  def publish(events) do
    events
    |> Enum.group_by(&instance_id/1, &rows/1)
    |> Enum.each(fn
      {id, rows} when is_binary(id) -> DeltaPublisher.publish_rows(id, List.flatten(rows), &deliver_rows/1)
      {_, rows} -> deliver_rows(List.flatten(rows))
    end)
  end

  @doc "Publishes an event with its rows as they stand now."
  @spec deliver(struct) :: any
  def deliver(%{item: item} = event), do: Rtc.handle_event(%{event | item: latest(item)})

  @doc false
  # an instance's pending rows, as `rows/1` keys them, published as events again: an index delta's rows go out as one
  def deliver_rows(rows) do
    {index, others} = Enum.split_with(rows, fn {key, _} -> match?({:index, _, _}, key) end)

    others
    |> Enum.sort_by(fn {{mod, _}, _} -> Enum.find_index(@events, & &1 == mod) end)
    |> Enum.each(fn {_, event} -> deliver(event) end)

    case index do
      [] -> :ok
      [{{:index, id, _}, _} | _] -> deliver(%PubSub.DevboxInstanceIndexUpdated{item: index_delta(id, index)})
    end
  end

  # an event as the rows it changed, keyed so a row's later change replaces one still pending
  defp rows(%PubSub.DevboxInstanceIndexUpdated{item: %DevboxInstance.IndexDelta{instance_id: id} = delta}) do
    Enum.map(delta.sessions, & {{:index, id, {:session, &1.id}}, &1}) ++
    Enum.map(delta.interactions, & {{:index, id, {:interaction, &1.id}}, &1}) ++
    (if delta.revision, do: [{{:index, id, :aggregate}, true}], else: [])
  end
  defp rows(%mod{item: %{id: id}} = event), do: [{{mod, id}, event}]
  defp rows(event), do: [{{event.__struct__, make_ref()}, event}]

  defp index_delta(id, rows) do
    Enum.reduce(rows, %DevboxInstance.IndexDelta{instance_id: id}, fn
      {{:index, _, {:session, _}}, s}, acc -> %{acc | sessions: [s | acc.sessions]}
      {{:index, _, {:interaction, _}}, i}, acc -> %{acc | interactions: [i | acc.interactions]}
      # set only to have `latest/1` read the aggregate as it stands
      {{:index, _, :aggregate}, _}, acc -> %{acc | revision: 0}
    end)
  end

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
