defmodule Console.PubSub.Consumers.DevboxRtc do
  @moduledoc """
  The ordered half of `Console.PubSub.Consumers.Rtc`: takes devbox instance, thread and index events in the order
  they were broadcast and hands them to `Console.Devboxes.LiveRows`.  A plain consumer, not a supervisor of tasks, so
  nothing reorders them on the way.
  """
  use GenStage
  require Console.Devboxes.LiveRows
  alias Console.Devboxes.LiveRows

  def start_link(arg \\ []), do: GenStage.start_link(__MODULE__, arg)

  @impl true
  def init(_) do
    {:consumer, :ok, subscribe_to: [{Console.PubSub.Broadcaster, max_demand: 100, selector: &__MODULE__.select?/1}]}
  end

  # runs in the broadcaster for every event, so it stays a cheap match
  def select?(%mod{}) when mod in LiveRows.events(), do: true
  def select?(_), do: false

  @impl true
  def handle_events(events, _from, state) do
    LiveRows.publish(events)
    {:noreply, [], state}
  end
end
