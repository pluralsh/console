defmodule Console.Devboxes.DeltaPublisher do
  @moduledoc """
  Publishes live devbox deltas off the `Ingest.PushInstanceDeltas` request, one process per instance.

  `Absinthe.Subscription.publish/3` runs every subscriber's document in the calling process, so publishing a batch
  inline held the gateway's one delta pusher (shared by every box on the cluster) for deltas x subscribers document
  runs.  An instance is the only unit whose deltas must stay in order, so each streaming instance gets its own
  publisher, started on its first batch: instances never wait on each other, and the gRPC call returns at once.

  A publisher that's been idle for `@idle` leaves the registry, so the next batch starts a fresh one, and keeps
  draining for `@grace` for any batch sent to it just before, then stops.  Deltas are live-only (viewers recover
  with `GetTimeline`), so a publisher that has fallen too far behind drops new batches rather than queueing without
  bound.
  """
  use Supervisor
  require Logger
  alias Console.Devboxes.DeltaPublisher.Instance

  @registry Console.Devboxes.DeltaPublisher.Registry
  @supervisor Console.Devboxes.DeltaPublisher.Instances
  @max_queue 2_000

  def start_link(_ \\ []), do: Supervisor.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    Supervisor.init([
      {Registry, keys: :unique, name: @registry},
      {DynamicSupervisor, strategy: :one_for_one, name: @supervisor}
    ], strategy: :one_for_all)
  end

  @doc false
  def registry(), do: @registry

  @doc """
  Hands an instance's deltas, in order, to its publisher.  `fun` publishes one delta.  Runs inline when the
  publisher isn't started.
  """
  @spec publish(binary, [term], (term -> any)) :: :ok
  def publish(_, [], _), do: :ok
  def publish(instance_id, deltas, fun) do
    case publisher(instance_id) do
      {:ok, pid} -> enqueue(pid, instance_id, deltas, fun)
      _ -> Enum.each(deltas, fun)
    end
    :ok
  end

  defp publisher(instance_id) do
    case Process.whereis(@supervisor) && Registry.lookup(@registry, instance_id) do
      nil -> :error
      [{pid, _}] -> {:ok, pid}
      [] ->
        case DynamicSupervisor.start_child(@supervisor, {Instance, instance_id}) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
          err -> err
        end
    end
  end

  defp enqueue(pid, instance_id, deltas, fun) do
    case Process.info(pid, :message_queue_len) do
      {:message_queue_len, n} when n >= @max_queue ->
        Logger.info("dropping #{length(deltas)} devbox deltas for instance #{instance_id}, its publisher is #{n} batches behind")
      _ -> GenServer.cast(pid, {:publish, deltas, fun})
    end
  end

  defmodule Instance do
    @moduledoc false
    use GenServer, restart: :temporary
    require Logger
    alias Console.Devboxes.DeltaPublisher

    @idle :timer.minutes(1)
    @grace :timer.seconds(5)

    def start_link(instance_id),
      do: GenServer.start_link(__MODULE__, instance_id, name: {:via, Registry, {DeltaPublisher.registry(), instance_id}})

    @impl true
    def init(instance_id), do: {:ok, %{id: instance_id, closing: false}, @idle}

    @impl true
    def handle_cast({:publish, deltas, fun}, state) do
      Enum.each(deltas, fn delta ->
        try do
          fun.(delta)
        rescue
          e -> Logger.error("publishing a devbox delta for instance #{state.id} failed: #{Exception.format(:error, e, __STACKTRACE__)}")
        end
      end)
      {:noreply, state, timeout(state)}
    end

    @impl true
    def handle_info(:timeout, %{closing: true} = state), do: {:stop, :normal, state}
    def handle_info(:timeout, state) do
      Registry.unregister(DeltaPublisher.registry(), state.id)
      {:noreply, %{state | closing: true}, @grace}
    end
    def handle_info(_, state), do: {:noreply, state, timeout(state)}

    defp timeout(%{closing: true}), do: @grace
    defp timeout(_), do: @idle
  end
end
