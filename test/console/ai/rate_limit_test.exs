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

  # headers as forwarded from a Kong AI gateway rate limiting a request, in Req's header format
  @kong %{
    "ratelimit-limit" => ["99"],
    "ratelimit-remaining" => ["89"],
    "ratelimit-reset" => ["1"],
    "x-ai-ratelimit-limit-minute-anthropic" => ["40000"],
    "x-ai-ratelimit-remaining-minute-anthropic" => ["0"],
    "x-ai-ratelimit-reset" => ["9"],
    "x-ai-ratelimit-reset-minute-anthropic" => ["9"],
    "x-ai-ratelimit-retry-after" => ["9"],
    "x-ai-ratelimit-retry-after-minute-anthropic" => ["9"],
    "x-ratelimit-limit-second" => ["99"],
    "x-ratelimit-remaining-second" => ["89"]
  }

  describe "gateway rate limit headers" do
    test "kong 429s are rate limited and honor x-ai-ratelimit-retry-after" do
      err = %ReqLLM.Error.API.Request{
        status: 429,
        reason: "AI token rate limit exceeded for provider(s): anthropic",
        headers: @kong
      }
      assert RateLimit.rate_limited?(err)
      assert RateLimit.retry_after(err) == 9_000
      assert RateLimit.pause(err, 5) in 9_001..10_000
    end

    test "exhausted rate limit headers signal a rate limit regardless of status" do
      assert RateLimit.rate_limited?(%{status: 403, headers: @kong})
      assert RateLimit.rate_limited?(%{status: 503, headers: %{"x-ai-ratelimit-retry-after" => ["3"]}})
      assert RateLimit.rate_limited?(%{status: 500, headers: [{"X-RateLimit-Remaining-Tokens", "0"}]})
    end

    test "limits with headroom and plain retry-after do not signal a rate limit" do
      refute RateLimit.rate_limited?(%{status: 500, headers: %{"ratelimit-remaining" => ["89"], "ratelimit-reset" => ["1"]}})
      refute RateLimit.rate_limited?(%{status: 503, headers: %{"retry-after" => ["5"]}})
    end

    test "only exhausted limits' resets are used when there is no explicit retry-after" do
      headers = %{
        "ratelimit-remaining" => ["89"],
        "ratelimit-reset" => ["1"],
        "x-ai-ratelimit-remaining-minute-anthropic" => ["0"],
        "x-ai-ratelimit-reset-minute-anthropic" => ["9"]
      }
      assert RateLimit.retry_after(%{headers: headers}) == 9_000
      assert RateLimit.retry_after(%{headers: Map.take(headers, ~w(ratelimit-remaining ratelimit-reset))}) == nil
    end

    test "parses provider specific formats" do
      assert RateLimit.retry_after(%{headers: %{"retry-after-ms" => ["1500"]}}) == 1500
      assert RateLimit.retry_after(%{headers: %{"retry-after" => ["2"], "x-ai-ratelimit-reset" => ["60"]}}) == 2_000
      assert RateLimit.retry_after(%{headers: %{
        "x-ratelimit-remaining-requests" => ["10"],
        "x-ratelimit-reset-requests" => ["6m0s"],
        "x-ratelimit-remaining-tokens" => ["0"],
        "x-ratelimit-reset-tokens" => ["1.5s"]
      }}) == 1_500

      reset = DateTime.utc_now() |> DateTime.add(60, :second) |> DateTime.to_iso8601()
      ms = RateLimit.retry_after(%{headers: %{"anthropic-ratelimit-tokens-remaining" => ["0"], "anthropic-ratelimit-tokens-reset" => [reset]}})
      assert ms in 58_000..60_000
    end

    test "large numeric resets are unix timestamps, not delays" do
      secs = System.os_time(:second) + 60
      ms = RateLimit.retry_after(%{headers: %{"x-ratelimit-remaining" => ["0"], "x-ratelimit-reset" => ["#{secs}"]}})
      assert ms in 58_000..60_000

      millis = System.os_time(:millisecond) + 5_000
      ms = RateLimit.retry_after(%{headers: %{"x-ratelimit-remaining" => ["0"], "x-ratelimit-reset" => ["#{millis}"]}})
      assert ms in 4_000..5_000

      past = System.os_time(:second) - 60
      assert RateLimit.retry_after(%{headers: %{"x-ratelimit-remaining" => ["0"], "x-ratelimit-reset" => ["#{past}"]}}) == 0
    end

    test "finds headers on a wrapped cause" do
      assert RateLimit.retry_after(%{status: 429, cause: %{headers: [{"x-ai-ratelimit-retry-after", "4"}]}}) == 4_000
    end
  end

  test "message text only counts when there is no status" do
    refute RateLimit.rate_limited?(%{status: 403, reason: "Access denied by rate limiting policy"})
    assert RateLimit.rate_limited?(%{status: nil, reason: "Too many requests"})
    assert RateLimit.rate_limited?(%{reason: %{reason: "throttled"}})
    refute RateLimit.rate_limited?(%{status: 500, reason: %{status: 429}})
  end
end
