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

  @doc "The wire-neutral map every sink serializes"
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
  end
end
