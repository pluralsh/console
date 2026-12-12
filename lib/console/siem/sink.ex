defmodule Console.Siem.Sink do
  @moduledoc "Behaviour for SIEM providers, delivering a batch of events through the provider's own ingest api"
  alias Console.Siem.{Event, Splunk}
  alias Console.Schema.DeploymentSettings.Siem

  @type opts :: [receive_timeout: pos_integer]

  @callback deliver(Siem.Sink.t, [Event.t], opts) :: :ok | {:error, term}

  def deliver(sink, events, opts \\ [])
  def deliver(%Siem.Sink{provider: :splunk} = sink, events, opts), do: Splunk.deliver(sink, events, opts)
  def deliver(sink, _, _), do: {:error, "unsupported siem provider #{inspect(sink)}"}
end
