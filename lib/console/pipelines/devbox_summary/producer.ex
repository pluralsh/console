defmodule Console.Pipelines.DevboxSummary.Producer do
  use Console.Pipelines.PollProducer
  alias Console.Devboxes.Summary

  def poll(demand), do: Summary.pollable(limit(demand))
end
