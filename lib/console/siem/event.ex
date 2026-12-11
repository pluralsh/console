defmodule Console.Siem.Event do
  @moduledoc """
  A provider-neutral audit record shipped to SIEM sinks.  Each sink maps it onto its own wire format.
  """
  alias Console.Schema.{User, AuditContext}

  @type t :: %__MODULE__{}

  defstruct [
    :id,
    :timestamp,
    :category,   # api | kas
    :type,       # the resource, eg service, cluster, workbench
    :action,     # create | update | delete | ...
    :actor,
    :item,
    :context,
    :details
  ]

  @doc "Builds an event with a fresh id and timestamp"
  @spec new(map | Keyword.t) :: t
  def new(attrs) do
    struct(__MODULE__, Map.new(attrs))
    |> Map.update!(:id, fn id -> id || Ecto.UUID.generate() end)
    |> Map.update!(:timestamp, fn ts -> ts || DateTime.utc_now() end)
  end

  @doc "A compact, secret-free description of the user who triggered an event"
  def actor(%User{} = user) do
    %{id: user.id, email: user.email, name: user.name, service_account: !!user.service_account}
  end
  def actor(_), do: nil

  def context(%AuditContext{} = ctx),
    do: Map.take(ctx, ~w(ip city country latitude longitude)a) |> Console.drop_nils()
  def context(_), do: nil

  @doc "The wire-neutral map every sink serializes, with every string made valid utf-8 so it always encodes"
  @spec to_map(t) :: map
  def to_map(%__MODULE__{} = event) do
    %{
      id: event.id,
      timestamp: DateTime.to_iso8601(event.timestamp),
      category: event.category,
      type: event.type,
      action: event.action,
      actor: event.actor,
      item: event.item,
      context: event.context,
      details: event.details
    }
    |> Console.drop_nils()
    |> sanitize()
  end

  # json can't carry invalid utf-8, and one bad byte in a client controlled string (like a request path) would otherwise
  # make the whole event, and so its batch, unsendable
  defp sanitize(%{__struct__: _} = struct), do: struct
  defp sanitize(%{} = map), do: Map.new(map, fn {k, v} -> {k, sanitize(v)} end)
  defp sanitize(list) when is_list(list), do: Enum.map(list, &sanitize/1)
  defp sanitize(bin) when is_binary(bin), do: String.replace_invalid(bin)
  defp sanitize(other), do: other
end
