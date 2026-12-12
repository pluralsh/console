defmodule Console.Buffers.Siem do
  @moduledoc """
  Batches events for one SIEM sink, keyed by the sink's name (so a single node collects each sink's events).

  The collector only collects.  A full (or waited out) batch is handed to a monitored task for delivery, so a slow or
  hung sink never blocks `submit/2` callers, and events keep accumulating, in order, while a delivery is in flight.  Only
  one delivery runs at a time, which keeps a sink's events ordered.

  A failed delivery puts its events back (up to a cap) and retries on a single timer, and size triggered flushes are
  paused until one succeeds, so an outage retries at the interval, not at the arrival rate of events.  It's only started
  once an event arrives, so an unconfigured SIEM costs no processes, and once drained it lingers briefly, stopping only if
  still idle with nothing queued (`Console.Siem.submit/1` retries the rare submit that lands on a process as it exits).
  It traps exits so a shutdown makes a final, time bounded attempt to deliver what it has.  Sink config is read at flush
  time so credentials never travel with events.
  """
  use Console.Buffer.Base, state: &build_state/1, lifespan: :timer.seconds(15)
  require Logger
  alias Console.Siem.Sink

  @flush_size 500
  @max_pending 10_000
  @interval :timer.seconds(15)
  @idle :timer.seconds(60)
  @shutdown_timeout :timer.seconds(4)

  # events are newest first.  inflight is the task delivering a batch, with the events it carries
  defmodule State, do: defstruct [:name, :timer, :inflight, events: [], count: 0, retrying: false]

  def build_state(_) do
    # lets terminate/2 run on shutdown, so the last batch isn't lost
    Process.flag(:trap_exit, true)
    %State{}
  end

  def handle_call({:submit, {name, event}}, _, %State{} = state) do
    state = %{state | name: name, events: [event | state.events], count: state.count + 1} |> cap() |> schedule()

    case state.count >= @flush_size and !state.retrying and is_nil(state.inflight) do
      true -> {:reply, :ok, state, {:continue, :flush}}
      false -> {:reply, :ok, state}
    end
  end

  def handle_continue(:flush, state), do: do_flush(state)

  def handle_info(:flush, state), do: do_flush(state)

  def handle_info({ref, result}, %State{inflight: {%Task{ref: ref}, sent}} = state) do
    Process.demonitor(ref, [:flush])
    delivered(state, sent, result)
  end
  def handle_info({:DOWN, ref, :process, _, reason}, %State{inflight: {%Task{ref: ref}, sent}} = state),
    do: delivered(state, sent, {:error, {:delivery_crashed, reason}})

  def handle_info(:idle, %State{events: [], inflight: nil} = state) do
    # a submit that's already queued is handled before we'd stop, otherwise it'd exit with the process
    case Process.info(self(), :message_queue_len) do
      {:message_queue_len, 0} -> {:stop, :normal, state}
      _ -> {:noreply, state}
    end
  end
  def handle_info(_, state), do: {:noreply, state}

  def terminate(_, %State{} = state) do
    case unsent(state) do
      [] -> :ok
      events -> deliver(state.name, events, receive_timeout: @shutdown_timeout)
    end
  end

  # what still needs delivering on shutdown: the pending events, and the ones in flight unless that delivery lands
  defp unsent(%State{inflight: nil, events: events}), do: events
  defp unsent(%State{inflight: {task, sent}, events: events}) do
    case Task.yield(task, @shutdown_timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, :ok} -> events
      _ -> events ++ sent
    end
  end

  defp do_flush(%State{events: []} = state), do: {:noreply, cancel(state)}
  # one delivery at a time, the next flush is armed when this one lands
  defp do_flush(%State{inflight: {_, _}} = state), do: {:noreply, cancel(state)}
  defp do_flush(%State{events: events, name: name} = state) do
    task = Task.async(fn -> deliver(name, events, []) end)
    {:noreply, %{cancel(state) | inflight: {task, events}, events: [], count: 0}}
  end

  defp delivered(%State{} = state, _, :ok) do
    state = %{state | inflight: nil, retrying: false}

    case state.events do
      [] ->
        Process.send_after(self(), :idle, @idle)
        {:noreply, state}
      _ -> {:noreply, arm(state)}
    end
  end
  defp delivered(%State{} = state, sent, {:error, err}) do
    Logger.error "failed to deliver #{length(sent)} events to siem sink #{state.name}: #{inspect(err)}"
    events = state.events ++ sent
    {:noreply, %{state | inflight: nil, retrying: true, events: events, count: length(events)} |> cap() |> arm()}
  end
  defp delivered(state, sent, other), do: delivered(state, sent, {:error, other})

  defp deliver(name, events, opts) do
    case Enum.find(Console.Siem.sinks(), & &1.name == name) do
      %{} = sink -> Sink.deliver(sink, Enum.reverse(events), opts)
      _ -> :ok # sink was removed or disabled, nothing left to deliver to
    end
  end

  # at most one pending flush timer, started by the first event of a batch (or the retry of a failed one)
  defp schedule(%State{timer: nil} = state), do: arm(state)
  defp schedule(state), do: state

  defp arm(%State{timer: nil} = state), do: %{state | timer: Process.send_after(self(), :flush, @interval)}
  defp arm(state), do: state

  defp cancel(%State{timer: nil} = state), do: state
  defp cancel(%State{timer: ref} = state) do
    Process.cancel_timer(ref)
    %{state | timer: nil}
  end

  defp cap(%State{count: count, events: events} = state) when count > @max_pending do
    %{state | events: Enum.take(events, @max_pending), count: @max_pending}
  end
  defp cap(state), do: state
end
