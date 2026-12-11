defmodule Console.Buffers.Siem do
  @moduledoc """
  Batches events for one SIEM sink, keyed by the sink's name (so a single node collects each sink's events).

  It flushes when a batch is full or has waited a flush interval, and is only started once an event arrives, so an
  unconfigured SIEM costs no processes.  Once drained it lingers briefly and stops only if it's still idle with nothing
  queued, so events submitted while a delivery was in flight are never dropped (and `Console.Siem.submit/1` retries the
  rare submit that lands on a process as it exits).

  A failed delivery keeps the batch (up to a cap) and retries on a single timer, and size triggered flushes are paused
  until it succeeds so an outage retries at the interval, not at the arrival rate of events.  The collector traps exits
  so a shutdown makes a final, time bounded attempt to deliver what it has.  Sink config is read at flush time so
  credentials never travel with events.
  """
  use Console.Buffer.Base, state: &build_state/1, lifespan: :timer.seconds(15)
  require Logger
  alias Console.Siem.Sink

  @flush_size 500
  @max_pending 10_000
  @interval :timer.seconds(15)
  @idle :timer.seconds(60)
  @shutdown_timeout :timer.seconds(4)

  defmodule State, do: defstruct [:name, :timer, events: [], count: 0, retrying: false]

  def build_state(_) do
    # lets terminate/2 run on shutdown, so the last batch isn't lost
    Process.flag(:trap_exit, true)
    %State{}
  end

  def handle_call({:submit, {name, event}}, _, %State{} = state) do
    state = %{state | name: name, events: [event | state.events], count: state.count + 1} |> cap() |> schedule()

    case state.count >= @flush_size and !state.retrying do
      true -> {:reply, :ok, state, {:continue, :flush}}
      false -> {:reply, :ok, state}
    end
  end

  def handle_continue(:flush, state), do: do_flush(state)

  def handle_info(:flush, state), do: do_flush(state)
  def handle_info(:idle, %State{events: []} = state) do
    # a submit that's already queued is handled before we'd stop, otherwise it'd exit with the process
    case Process.info(self(), :message_queue_len) do
      {:message_queue_len, 0} -> {:stop, :normal, state}
      _ -> {:noreply, state}
    end
  end
  def handle_info(_, state), do: {:noreply, state}

  def terminate(_, %State{events: [_ | _]} = state), do: deliver(state, receive_timeout: @shutdown_timeout)
  def terminate(_, _), do: :ok

  defp do_flush(%State{} = state) do
    state = cancel(state)

    case state.events do
      [] -> {:noreply, state}
      _ ->
        case deliver(state, []) do
          :ok ->
            Process.send_after(self(), :idle, @idle)
            {:noreply, %{state | events: [], count: 0, retrying: false}}
          {:error, err} ->
            Logger.error "failed to deliver #{state.count} events to siem sink #{state.name}: #{inspect(err)}"
            {:noreply, %{state | retrying: true} |> arm()}
        end
    end
  end

  defp deliver(%State{events: events, name: name}, opts) do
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
