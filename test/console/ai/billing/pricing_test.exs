defmodule Console.AI.Billing.PricingTest do
  use ExUnit.Case, async: true
  alias Console.AI.Billing.Pricing

  # gpt-5.6-terra: $2/m input, $0.20/m cache read, $12/m output
  describe "#normalize/3" do
    test "the benchmark model is billed one to one" do
      %{input: i, output: o, reasoning: r} =
        Pricing.normalize("openai", "gpt-5.6-terra", %{input_tokens: 1_000, output_tokens: 500, reasoning_tokens: 100})

      assert_in_delta i, 1_000, 0.001
      assert_in_delta o, 400, 0.001
      assert_in_delta r, 100, 0.001
    end

    test "cached input is billed at the cache read rate" do
      %{input: i} = Pricing.normalize("openai", "gpt-5.6-terra", %{input_tokens: 1_000, cached_tokens: 500})

      # 500 uncached + 500 cached at a tenth of the input rate
      assert_in_delta i, 550, 0.001
    end

    test "the cache_read_tokens counter is billed like cached_tokens" do
      %{input: i} = Pricing.normalize("openai", "gpt-5.6-terra", %{input_tokens: 1_000, cache_read_tokens: 500})

      assert_in_delta i, 550, 0.001
    end

    # bedrock's claude sonnet 4.5, priced from the model db (which reprices it now and then): 1k uncached input,
    # 10k cache reads and 2k cache writes, in benchmark credits
    @bedrock_sonnet "anthropic.claude-sonnet-4-5-20250929-v1:0"
    defp bedrock_sonnet_input() do
      %{input: input, cache_read: read, cache_write: write} = Pricing.rates("bedrock", @bedrock_sonnet)
      (1_000 * input + 10_000 * read + 2_000 * write) / Pricing.benchmark().input
    end

    test "cache counters reported on top of the input are added to it" do
      usage = %{
        input_tokens: 1_000,
        output_tokens: 0,
        cache_read_tokens: 10_000,
        cache_write_tokens: 2_000,
        input_includes_cached: false
      }

      %{input: i} = Pricing.normalize("bedrock", @bedrock_sonnet, usage)

      assert_in_delta i, bedrock_sonnet_input(), 0.001
    end

    test "cache writes included in the input are billed at the cache write rate" do
      usage = %{input_tokens: 13_000, cached_tokens: 10_000, cache_creation_tokens: 2_000}

      %{input: i} = Pricing.normalize("bedrock", @bedrock_sonnet, usage)

      assert_in_delta i, bedrock_sonnet_input(), 0.001
    end

    test "other models are converted into benchmark credits by price" do
      # claude-sonnet-5-5: $2/m input, $10/m output
      %{input: i, output: o} =
        Pricing.normalize("anthropic", "claude-sonnet-5-5", %{input_tokens: 1_200, output_tokens: 1_200})

      assert_in_delta i, 1_200, 0.001
      assert_in_delta o, 1_000, 0.001
    end

    test "bifrost provider names map onto the model db" do
      # bedrock's claude sonnet 4.5: $3.30/m input, $16.50/m output in llm_db 2026.12.2
      %{input: i, output: o} =
        Pricing.normalize("bedrock", "anthropic.claude-sonnet-4-5-20250929-v1:0", %{input_tokens: 2_000, output_tokens: 1_200})

      assert_in_delta i, 3_300, 0.001
      assert_in_delta o, 1_650, 0.001
    end

    test "dated snapshots fall back to their base model" do
      %{input: i} = Pricing.normalize("openai", "gpt-5.6-terra-2026-10-01", %{input_tokens: 1_000})
      assert_in_delta i, 1_000, 0.001
    end

    test "unknown models are billed at the benchmark rate" do
      %{input: i, output: o} = Pricing.normalize("openai", "some-unknown-model", %{input_tokens: 1_000, output_tokens: 10})

      assert_in_delta i, 1_000, 0.001
      assert_in_delta o, 10, 0.001
    end
  end
end
