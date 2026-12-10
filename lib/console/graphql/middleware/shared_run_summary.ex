defmodule Console.Middleware.SharedRunSummary do
  @moduledoc """
  Public projections of a shared devbox run and its PRs. Resolve fields directly
  from the projection so nested resolvers cannot traverse private associations.
  """
  @behaviour Absinthe.Middleware
  defstruct [:fields]

  @run_fields ~w(id runner_type repository prompt status mode shared todos analysis error branch head_branch
                 inserted_at updated_at)a
  @pr_fields ~w(id url title creator status inserted_at updated_at)a

  def new(run, prs) do
    summaries = Enum.map(prs, &%__MODULE__{fields: Map.take(&1, @pr_fields)})
    %__MODULE__{fields: Map.put(Map.take(run, @run_fields), :pull_requests, summaries)}
  end

  @impl true
  def call(res, :__typename), do: res
  def call(%{state: :unresolved, source: %__MODULE__{fields: fields}} = res, key),
    do: Absinthe.Resolution.put_result(res, {:ok, Map.get(fields, key)})
  def call(res, _), do: res
end
