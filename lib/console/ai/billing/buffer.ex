defmodule Console.AI.Billing.Buffer do
  @moduledoc """
  Per-node buffer of billable llm usage, in benchmark-normalized tokens per line item (input, output and reasoning).
  On every flush interval it carves whole units of 1m tokens off each line item and reports them to Plural, keeping
  the remainder for the next flush.  A report keeps its idempotency key until Plural accepts it, so a failed flush is
  retried as-is without double billing.
  """
  use GenServer
  require Logger
  alias Console.Plural.Billing

  @unit 1_000_000

  defmodule State do
    defstruct [input: 0.0, output: 0.0, reasoning: 0.0, pending: nil]
  end

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: opts[:name] || __MODULE__)
  end

  def init(_) do
    Process.flag(:trap_exit, true)
    :timer.send_interval(Console.conf(:ai_billing_interval), :flush)
    {:ok, %State{}}
  end

  @spec add(GenServer.server, number, number, number) :: :ok
  def add(server \\ __MODULE__, input, output, reasoning),
    do: GenServer.cast(server, {:add, input, output, reasoning})

  @spec flush(GenServer.server) :: State.t
  def flush(server \\ __MODULE__), do: GenServer.call(server, :flush, :timer.seconds(30))

  def handle_cast({:add, input, output, reasoning}, %State{} = state) do
    {:noreply, %{state |
      input: state.input + max(input, 0),
      output: state.output + max(output, 0),
      reasoning: state.reasoning + max(reasoning, 0)
    }}
  end

  def handle_call(:flush, _, state) do
    state = do_flush(state)
    {:reply, state, state}
  end

  def handle_info(:flush, state), do: {:noreply, do_flush(state)}
  def handle_info(_, state), do: {:noreply, state}

  def terminate(_, state), do: do_flush(state)

  # a retried report only carries the units carved off when it first failed, so once it's accepted, flush again to
  # report any whole units buffered since.  Otherwise shutdown, which only flushes once, would drop them.
  defp do_flush(state) do
    case take(state) do
      %State{pending: %{} = report} = state ->
        case Billing.record_ai_usage(report) do
          {:ok, _} -> do_flush(%{state | pending: nil})
          err ->
            Logger.error "failed to report ai usage #{inspect(report)}: #{inspect(err)}"
            state
        end
      state -> state
    end
  end

  defp take(%State{pending: %{}} = state), do: state
  defp take(%State{} = state) do
    case Enum.map(~w(input output reasoning)a, &units(Map.get(state, &1))) do
      [0, 0, 0] -> state
      [i, o, r] ->
        %{state |
          input: state.input - i * @unit,
          output: state.output - o * @unit,
          reasoning: state.reasoning - r * @unit,
          pending: %{id: Ecto.UUID.generate(), input: i, output: o, reasoning: r}
        }
    end
  end

  defp units(tokens), do: trunc(tokens / @unit)
end
