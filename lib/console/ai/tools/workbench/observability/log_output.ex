defmodule Console.AI.Tools.Workbench.Observability.LogOutput do
  @moduledoc """
  The model-facing encoding of log lines, shared by the log tools.  Repeating every line's full label set and an ISO
  timestamp dominates token usage, so like metrics series, labels are sent once: the ones every line shares under
  `common_labels`, and the rest per stream of lines sharing them, each line as a `[unix_millis, message]` pair.
  Streams come in the order their first line did, and keep their lines in the order they were returned.
  """
  @entry_format "[unix_millis, message]"

  @type log :: %{timestamp: DateTime.t | nil, message: binary | nil, labels: map | nil}

  @spec model_output([log]) :: map
  def model_output(logs) when is_list(logs) do
    logs = Enum.map(logs, &Map.update(&1, :labels, %{}, fn labels -> Map.new(labels || %{}) end))
    common = common_labels(logs)

    %{entry_format: @entry_format, streams: streams(logs, common)}
    |> maybe_put(:common_labels, common)
  end

  defp common_labels([]), do: %{}
  defp common_labels([%{labels: first} | rest]) do
    Enum.reduce(rest, first, fn %{labels: labels}, common ->
      Map.filter(common, fn {k, v} -> Map.get(labels, k) == v end)
    end)
  end

  defp streams(logs, common) do
    common_keys = Map.keys(common)

    {order, groups} =
      Enum.reduce(logs, {[], %{}}, fn %{labels: labels} = log, {order, groups} ->
        key = Map.drop(labels, common_keys)
        entry = [unix_millis(log[:timestamp]), log[:message]]

        case groups do
          %{^key => entries} -> {order, Map.put(groups, key, [entry | entries])}
          _ -> {[key | order], Map.put(groups, key, [entry])}
        end
      end)

    order
    |> Enum.reverse()
    |> Enum.map(fn key -> maybe_put(%{entries: Enum.reverse(groups[key])}, :labels, key) end)
  end

  defp unix_millis(%DateTime{} = ts), do: DateTime.to_unix(ts, :millisecond)
  defp unix_millis(ts), do: ts

  defp maybe_put(map, _, v) when v == %{}, do: map
  defp maybe_put(map, k, v), do: Map.put(map, k, v)
end
