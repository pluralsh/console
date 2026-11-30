defmodule Console.AI.RateLimitTest do
  use ExUnit.Case, async: true
  alias Console.AI.RateLimit

  @opts [sleep: &Function.identity/1]

  test "does not retry unless enabled" do
    assert {:error, %{status: 429}} = RateLimit.retry(fn -> {:error, %{status: 429}} end, @opts)
  end

  test "retries 429s until success" do
    RateLimit.enable()
    {:ok, agent} = Agent.start_link(fn -> 0 end)
    fun = fn ->
      case Agent.get_and_update(agent, &{&1, &1 + 1}) do
        n when n < 3 -> {:error, %{status: 429}}
        _ -> {:ok, :done}
      end
    end
    assert {:ok, :done} = RateLimit.retry(fun, @opts)
  end

  test "does not retry other errors" do
    RateLimit.enable()
    assert {:error, %{status: 500}} = RateLimit.retry(fn -> {:error, %{status: 500}} end, @opts)
  end

  test "gives up after max elapsed" do
    RateLimit.enable()
    assert {:error, %{status: 429}} = RateLimit.retry(fn -> {:error, %{status: 429}} end, @opts ++ [max_elapsed: 0])
  end

  test "parses retry-after" do
    assert RateLimit.retry_after(%{headers: [{"Retry-After", "7"}]}) == 7000
    assert RateLimit.retry_after(%{reason: %{headers: %{"retry-after" => ["1.5"]}}}) == 1500
    assert RateLimit.retry_after(%{headers: []}) == nil
    assert RateLimit.pause(%{headers: [{"retry-after", "30"}]}, 0) >= 30_000
  end
end
