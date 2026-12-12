defmodule Console.Siem.Splunk do
  @moduledoc """
  Delivers events to a Splunk HTTP Event Collector.  A batch is a single POST to `/services/collector/event`
  with the events concatenated as json objects, see
  https://help.splunk.com/en/splunk-cloud-platform/get-started/get-data-in/10.8/get-data-with-http-event-collector/http-event-collector-examples
  """
  @behaviour Console.Siem.Sink
  require Logger
  alias Console.Siem.Event
  alias Console.Schema.DeploymentSettings.Siem.{Sink, Splunk}

  @path "/services/collector/event"

  @impl true
  def deliver(sink, events, opts \\ [])
  def deliver(%Sink{splunk: %Splunk{} = splunk}, [_ | _] = events, opts) do
    Req.post(
      Path.join(splunk.endpoint, @path),
      body: body(splunk, events),
      headers: [{"authorization", "Splunk #{splunk.token}"}, {"content-type", "application/json"}],
      retry: false,
      receive_timeout: Keyword.get(opts, :receive_timeout, :timer.seconds(30))
    )
    |> case do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status, body: body}} -> {:error, "splunk hec responded #{status}: #{inspect(body)}"}
      {:error, err} -> {:error, err}
    end
  end
  def deliver(_, [], _), do: :ok
  def deliver(_, _, _), do: {:error, "splunk sink is missing its configuration"}

  @doc "The HEC wire format for a batch: concatenated json envelopes"
  def body(%Splunk{} = splunk, events) do
    Enum.flat_map(events, &encode(splunk, &1))
    |> Enum.join("\n")
  end

  # an event that can't be encoded is dropped rather than failing its whole batch, which would be retried forever
  defp encode(splunk, event) do
    [Jason.encode!(envelope(splunk, event))]
  rescue
    err ->
      Logger.warning "dropping a siem event that can't be encoded: #{Exception.message(err) |> String.slice(0, 120)}"
      []
  end

  defp envelope(%Splunk{} = splunk, %Event{} = event) do
    %{
      time: DateTime.to_unix(event.timestamp, :millisecond) / 1000,
      source: splunk.source,
      sourcetype: splunk.source_type,
      index: splunk.index,
      host: splunk.host,
      event: Event.to_map(event)
    }
    |> Console.drop_nils()
  end
end
