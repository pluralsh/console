defprotocol Console.PubSub.Siemable do
  @moduledoc """
  Converts a pubsub event into a `Console.Siem.Event` to be exported to SIEM sinks, or `:ok` to skip it
  """
  @fallback_to_any true
  @spec siem(struct) :: Console.Siem.Event.t | :ok
  def siem(event)
end

defimpl Console.PubSub.Siemable, for: Any do
  def siem(_), do: :ok
end
