defmodule Console.Siem.Sink do
  @moduledoc "Behaviour for SIEM providers, delivering a batch of events through the provider's own ingest api"
  alias Console.Siem.{Event, Splunk}
  alias Console.Schema.DeploymentSettings.Siem

  @callback deliver(Siem.Sink.t, [Event.t]) :: :ok | {:error, term}

  def deliver(%Siem.Sink{provider: :splunk} = sink, events), do: Splunk.deliver(sink, events)
  def deliver(sink, _), do: {:error, "unsupported siem provider #{inspect(sink)}"}
end
