defmodule Console.Siem do
  @moduledoc """
  Exports audit events to the SIEM sinks configured in `DeploymentSettings`.

  Nothing runs unless a sink is configured: `Console.PubSub.Consumers.Siem` filters on `enabled?/0` when
  events are published, and collectors are only started lazily when an event is actually submitted for a sink.
  """
  use Nebulex.Caching
  alias Console.Buffer.Orchestrator
  alias Console.Buffers.Siem, as: Collector
  alias Console.Siem.Event
  alias Console.Schema.{DeploymentSettings, User}
  alias Console.Schema.DeploymentSettings.Siem

  @local_adapter Console.conf(:local_cache)

  @doc """
  The sinks currently configured and enabled.  Cached node-locally for a minute, since this is read for
  every published event
  """
  @spec sinks() :: [Siem.Sink.t]
  @decorate cacheable(cache: @local_adapter, key: :siem_sinks, opts: [ttl: :timer.minutes(1)])
  def sinks() do
    case Console.Deployments.Settings.fetch_consistent() do
      %DeploymentSettings{siem: %Siem{} = siem} -> Siem.active(siem)
      _ -> []
    end
  end

  @spec enabled?() :: boolean
  def enabled?(), do: sinks() != []

  @doc "Fans an event out to every configured sink's collector"
  @spec submit(Event.t) :: :ok
  def submit(%Event{} = event) do
    Enum.each(sinks(), fn %{name: name} -> submit(name, event, 1) end)
  end

  # a collector stops itself once idle, so a submit can land on a process that's just exiting.  The next attempt
  # starts a fresh one.
  defp submit(name, event, retries) do
    Orchestrator.submit(Collector, name, {name, event})
  catch
    :exit, _ when retries > 0 -> submit(name, event, retries - 1)
  end

  @doc "Records a request proxied to a cluster through KAS"
  @spec kas_request(User.t | nil, map) :: :ok
  def kas_request(actor, %{} = attrs) do
    if enabled?() do
      Event.new(
        category: :kas,
        type: :cluster_request,
        action: attrs[:method],
        actor: Event.actor(actor),
        item: %{id: attrs[:cluster_id]},
        details: Map.take(attrs, [:method, :path, :response_code]) |> Console.drop_nils()
      )
      |> submit()
    else
      :ok
    end
  end
end
