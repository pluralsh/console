defmodule Console.Buffers.Siem do
  @moduledoc """
  Batches events for one SIEM sink, keyed by the sink's name (so a single node collects each sink's events).

  It flushes when the batch is full or its lifespan elapses, and is only started once an event arrives, so
  an unconfigured SIEM costs no processes.  A failed delivery keeps the batch (up to a cap) and retries on the
  next interval, and the buffer stops once it has been drained.  Sink config is read at flush time so
  credentials never travel with events and edits apply to buffered batches.
  """
  use Console.Buffer.Base, state: &build_state/1, lifespan: :timer.seconds(15)
  require Logger
  alias Console.Siem.Sink

  @flush_size 500
  @max_pending 10_000

  defmodule State, do: defstruct [:name, events: [], count: 0]

  def build_state(_), do: %State{}

  def handle_call({:submit, {name, event}}, _, %State{events: events, count: count} = state) do
    state = %{state | name: name, events: [event | events], count: count + 1} |> cap()
    case state.count >= @flush_size do
      true -> {:reply, :ok, state, {:continue, :flush}}
      false -> {:reply, :ok, state}
    end
  end

  def handle_continue(:flush, state), do: do_flush(state)
  def handle_info(:flush, state), do: do_flush(state)
  def handle_info(_, state), do: {:noreply, state}

  def terminate(_, %State{events: [_ | _]} = state), do: deliver(state)
  def terminate(_, _), do: :ok

  defp do_flush(%State{} = state) do
    case deliver(state) do
      :ok -> {:stop, :shutdown, %{state | events: [], count: 0}}
      {:error, err} ->
        Logger.error "failed to deliver #{state.count} events to siem sink #{state.name}: #{inspect(err)}"
        Process.send_after(self(), :flush, :timer.seconds(15))
        {:noreply, state}
    end
  end

  defp deliver(%State{events: events, name: name}) do
    case Enum.find(Console.Siem.sinks(), & &1.name == name) do
      %{} = sink -> Sink.deliver(sink, Enum.reverse(events))
      _ -> :ok # sink was removed or disabled, nothing left to deliver to
    end
  end

  defp cap(%State{count: count, events: events} = state) when count > @max_pending do
    %{state | events: Enum.take(events, @max_pending), count: @max_pending}
  end
  defp cap(state), do: state
end
