defmodule Console.Siem.Events do
  @moduledoc "Derives a SIEM resource type and action from the name of a pubsub event"

  # order matters, longer suffixes first
  @actions [
    {"HardDeleted", :hard_delete},
    {"Created", :create},
    {"Updated", :update},
    {"Upserted", :upsert},
    {"Deleted", :delete},
    {"Approved", :approve},
    {"Detached", :detach},
    {"Requested", :request}
  ]

  @doc "eg Console.PubSub.WorkbenchCronCreated -> {:workbench_cron, :create}"
  @spec describe(module) :: {atom, atom}
  def describe(event) do
    name = event |> Module.split() |> List.last()

    case Enum.find(@actions, fn {suffix, _} -> String.ends_with?(name, suffix) end) do
      {suffix, action} -> {name |> String.replace_suffix(suffix, "") |> Macro.underscore() |> String.to_atom(), action}
      nil -> {Macro.underscore(name) |> String.to_atom(), :unknown}
    end
  end

  @doc "A compact reference to the resource an event touched"
  @spec item(term) :: map | nil
  def item(%{id: id} = item) do
    %{id: id, name: Map.get(item, :name) || Map.get(item, :handle) || Map.get(item, :title)}
    |> Console.drop_nils()
  end
  def item(_), do: nil
end
