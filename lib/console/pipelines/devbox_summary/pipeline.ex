defmodule Console.Pipelines.DevboxSummary.Pipeline do
  use Console.Pipelines.Consumer, demand: 10
  alias Console.Devboxes.Summary
  require Logger

  def handle_event(instance) do
    case Summary.summarize_due(instance) do
      {:ok, _} -> Logger.info("summarized devbox instance #{instance.id}")
      err -> Logger.warning("failed to summarize devbox instance #{instance.id}: #{inspect(err)}")
    end
  end
end
