defmodule Console.Plural.Billing do
  use Console.Plural.Base

  defmodule Mutation, do: defstruct [:recordAiUsage]

  @doc """
  Reports ai usage, in units of 1m benchmark-normalized tokens per line item, to be billed against this console's
  Plural account
  """
  @spec record_ai_usage(%{id: binary, input: integer, output: integer, reasoning: integer}) :: {:ok, integer} | Console.error
  def record_ai_usage(attrs) do
    record_ai_usage_mutation()
    |> Client.run(%{attributes: attrs}, %Mutation{})
    |> when_ok(& &1.recordAiUsage)
  end
end
