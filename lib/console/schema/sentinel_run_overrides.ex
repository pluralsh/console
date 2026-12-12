defmodule Console.Schema.SentinelRunOverrides do
  @moduledoc """
  Overrides for a single sentinel run.  They can only narrow what the sentinel targets: an integration test's clusters
  must have every one of its tags, so an extra tag is one more constraint, while a tag that disagrees with one the test
  already has would retarget it, and is rejected.
  """
  use Console.Schema.Base
  alias Console.Schema.Sentinel.SentinelCheck

  embedded_schema do
    field :tags, :map
  end

  @doc "Validates the overrides against the checks they'll be applied to"
  @spec changeset(map, [SentinelCheck.t]) :: Ecto.Changeset.t
  def changeset(attrs, checks) do
    %__MODULE__{}
    |> cast(attrs, [:tags])
    |> update_change(:tags, &stringify/1)
    |> validate_change(:tags, fn :tags, tags ->
      case Enum.find_value(test_tags(checks), &conflict(&1, tags)) do
        nil -> []
        msg -> [tags: msg]
      end
    end)
  end

  @doc "The checks with the overrides applied"
  @spec apply_to(t, [SentinelCheck.t]) :: [SentinelCheck.t]
  def apply_to(%__MODULE__{tags: %{} = tags}, checks) when map_size(tags) > 0 do
    Enum.map(checks, fn
      %SentinelCheck{type: :integration_test, configuration: %{integration_test: %{}}} = check ->
        update_in(check.configuration.integration_test.tags, &Map.merge(&1 || %{}, tags))
      check -> check
    end)
  end
  def apply_to(_, checks), do: checks

  defp test_tags(checks) do
    for %SentinelCheck{type: :integration_test, configuration: %{integration_test: %{} = test}} <- checks,
      do: test.tags || %{}
  end

  defp conflict(existing, overrides) do
    Enum.find_value(overrides, fn {name, value} ->
      case existing do
        %{^name => current} when current != value ->
          "#{name}=#{value} conflicts with the sentinel's #{name}=#{current}, overrides can only narrow the clusters a sentinel targets"
        _ -> nil
      end
    end)
  end

  defp stringify(%{} = tags), do: Map.new(tags, fn {k, v} -> {to_string(k), to_string(v)} end)
  defp stringify(tags), do: tags
end
