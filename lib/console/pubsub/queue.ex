defmodule Console.PubSub.Queue do
  @moduledoc """
  One consumer's events, waiting for it to ask for them (see `Console.PubSub.Broadcaster`).

  It holds at most `max` events (`:pubsub_max_queue`), and drops its oldest to take a new one past that: a consumer
  that stalls or falls behind sheds its own backlog rather than holding it in memory until the node runs out, and
  never holds back any other consumer's events.  Drops are counted, logged and reported (`stats/1`).
  """
  use GenStage
  require Logger

  @default_max 5_000

  def start_link(opts), do: GenStage.start_link(__MODULE__, opts, name: Keyword.fetch!(opts, :name))

  @doc "Queues `event` on the named queue, a no-op if it isn't running"
  @spec push(atom, term) :: :ok
  def push(name, event), do: GenStage.cast(name, {:push, event})

  @doc "How many events a queue holds and has dropped, nil if it isn't running or doesn't answer"
  @spec stats(atom) :: %{length: non_neg_integer, dropped: non_neg_integer} | nil
  def stats(name) do
    GenStage.call(name, :stats, 1_000)
  catch
    :exit, _ -> nil
  end

  @impl true
  def init(opts) do
    max = Keyword.get(opts, :max) || Console.conf(:pubsub_max_queue, @default_max)
    {:producer, %{name: opts[:name], queue: :queue.new(), length: 0, demand: 0, max: max, dropped: 0}}
  end

  @impl true
  def handle_cast({:push, event}, state), do: state |> enqueue(event) |> dispatch([])

  @impl true
  def handle_demand(demand, state), do: dispatch(%{state | demand: state.demand + demand}, [])

  @impl true
  def handle_call(:stats, _, state), do: {:reply, Map.take(state, [:length, :dropped]), [], state}

  defp enqueue(%{length: len, max: max} = state, event) when len >= max do
    {_, queue} = :queue.out(state.queue)
    dropped = state.dropped + 1
    if dropped == 1 or rem(dropped, 1_000) == 0,
      do: Logger.warning("pubsub queue #{inspect(state.name)} is full at #{max} events, dropped #{dropped} so far")
    %{state | queue: :queue.in(event, queue), dropped: dropped}
  end
  defp enqueue(state, event), do: %{state | queue: :queue.in(event, state.queue), length: state.length + 1}

  defp dispatch(%{demand: 0} = state, events), do: {:noreply, Enum.reverse(events), state}
  defp dispatch(%{length: 0} = state, events), do: {:noreply, Enum.reverse(events), state}
  defp dispatch(state, events) do
    {{:value, event}, queue} = :queue.out(state.queue)
    dispatch(%{state | queue: queue, length: state.length - 1, demand: state.demand - 1}, [event | events])
  end
end
