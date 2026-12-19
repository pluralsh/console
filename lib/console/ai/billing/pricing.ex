defmodule Console.AI.Billing.Pricing do
  @moduledoc """
  Normalizes token usage across models into credits, using the per-token costs in req_llm's model db.

  Credits are benchmarked against a single model (`gpt-5.6-terra` by default): a model's tokens are converted into
  the number of benchmark tokens that would cost the same, separately for each line item:

  * `input` - prompt tokens at the model's input rate, with prompt cache reads and writes at its cache read and write
    rates, in benchmark input tokens
  * `output` - non-reasoning completion tokens at the model's output rate, in benchmark output tokens
  * `reasoning` - reasoning tokens at the model's reasoning rate (or its output rate), in benchmark output tokens

  Models missing from the db are billed as if they were the benchmark.
  """
  use Nebulex.Caching
  require Logger

  @local_cache Console.conf(:local_cache)

  # used if the benchmark model is ever missing from the db, so billing can't break on a req_llm upgrade
  @fallback_benchmark %{input: 2.0, output: 12.0, cache_read: 0.2}

  # nexus reports bifrost provider names, console reports its own provider atoms
  @specs %{
    "openai" => ~w(openai azure),
    "openai_compatible" => ~w(openai),
    "openai-compatible" => ~w(openai),
    "azure" => ~w(azure openai),
    "anthropic" => ~w(anthropic),
    "bedrock" => ~w(amazon-bedrock anthropic),
    "vertex" => ~w(google-vertex google-vertex-anthropic google anthropic),
    "gemini" => ~w(google google-vertex),
    "xai" => ~w(xai)
  }
  @fallback_specs ~w(openai anthropic)

  @type line_items :: %{input: float, output: float, reasoning: float}
  @type rates :: %{input: number, output: number, cache_read: number | nil, cache_write: number | nil, reasoning: number | nil}

  @doc """
  Converts a usage map (`input_tokens`, `output_tokens`, `cached_tokens`, `reasoning_tokens`) for the given provider
  and model into benchmark-equivalent tokens per line item.  `output_tokens` includes reasoning tokens, as providers
  report them.

  Cache reads (`cache_read_tokens`, or its alias `cached_tokens`) and cache writes (`cache_write_tokens`, or its alias
  `cache_creation_tokens`) are billed at the model's cache read and write rates.  By default `input_tokens` is taken
  to include them, as openai reports it.  With `input_includes_cached: false`, as req_llm reports anthropic and
  bedrock usage, `input_tokens` is only the uncached input, and the cache counters are billed on top of it.
  """
  @spec normalize(atom | binary | nil, binary | nil, map) :: line_items
  def normalize(provider, model, usage) do
    bench = benchmark()
    rates = rates(provider, model) || bench

    {uncached, read, write} = input_counts(usage)
    output = count(usage, :output_tokens)
    reasoning = min(count(usage, :reasoning_tokens), output)

    input_cost =
      uncached * rate(rates, :input, bench) +
        read * cache_rate(rates, :cache_read, bench) +
        write * cache_rate(rates, :cache_write, bench)

    %{
      input: input_cost / bench.input,
      output: (output - reasoning) * rate(rates, :output, bench) / bench.output,
      reasoning: reasoning * (Map.get(rates, :reasoning) || rate(rates, :output, bench)) / bench.output
    }
  end

  @doc """
  The rates of the benchmark model all credits are normalized to
  """
  @spec benchmark() :: rates
  @decorate cacheable(cache: @local_cache, key: :ai_billing_benchmark, opts: [ttl: :timer.hours(1)])
  def benchmark() do
    with {:ok, %LLMDB.Model{cost: %{input: i, output: o} = cost}} when is_number(i) and is_number(o) and i > 0 and o > 0 <-
           LLMDB.model(Console.conf(:ai_billing_benchmark)) do
      cost
    else
      _ ->
        Logger.error "ai billing benchmark #{Console.conf(:ai_billing_benchmark)} has no pricing, using fallback rates"
        @fallback_benchmark
    end
  end

  @doc """
  The per-token rates for a model, or nil if it can't be found in the model db
  """
  @spec rates(atom | binary | nil, binary | nil) :: rates | nil
  def rates(provider, model) when is_binary(model) and byte_size(model) > 0 do
    case lookup(provider, model) do
      :unknown -> nil
      rates -> rates
    end
  end
  def rates(_, _), do: nil

  # misses are cached as :unknown, so an unpriced model doesn't hit the db and warn on every call
  @decorate cacheable(cache: @local_cache, key: {:ai_billing_rates, provider, model}, opts: [ttl: :timer.hours(1)])
  defp lookup(provider, model) do
    candidates = Enum.uniq(Map.get(@specs, to_string(provider), []) ++ @fallback_specs)

    for spec <- candidates, id <- model_ids(model) do
      "#{spec}:#{id}"
    end
    |> Enum.find_value(fn spec ->
      case LLMDB.model(spec) do
        {:ok, %LLMDB.Model{cost: %{input: i, output: o} = cost}} when is_number(i) and is_number(o) -> cost
        _ -> nil
      end
    end)
    |> case do
      nil ->
        Logger.warning "no pricing for ai model #{provider}/#{model}, billing it at the benchmark rate"
        :unknown
      rates -> rates
    end
  end

  # also try the model without a dated snapshot suffix, eg gpt-5.6-terra-2026-10-01 -> gpt-5.6-terra
  defp model_ids(model) do
    Enum.uniq([model, String.replace(model, ~r/-(\d{4}-\d{2}-\d{2}|\d{8})$/, "")])
  end

  defp rate(rates, key, bench) do
    case Map.get(rates, key) do
      n when is_number(n) -> n
      _ -> Map.fetch!(bench, key)
    end
  end

  # the uncached input, cache read and cache write token counts of a usage
  defp input_counts(usage) do
    input = count(usage, :input_tokens)
    read = count(usage, :cache_read_tokens, :cached_tokens)
    write = count(usage, :cache_write_tokens, :cache_creation_tokens)

    case Map.get(usage, :input_includes_cached, Map.get(usage, "input_includes_cached")) do
      false -> {input, read, write}
      _ ->
        read = min(read, input)
        write = min(write, input - read)
        {input - read - write, read, write}
    end
  end

  # models without a cache rate in the db are billed their input rate for cached tokens
  defp cache_rate(rates, key, bench) do
    case Map.get(rates, key) do
      n when is_number(n) -> n
      _ -> rate(rates, :input, bench)
    end
  end

  defp count(usage, key, fallback) do
    case count(usage, key) do
      0 -> count(usage, fallback)
      n -> n
    end
  end

  defp count(%{} = usage, key) do
    case Map.get(usage, key) do
      n when is_integer(n) and n > 0 -> n
      _ -> 0
    end
  end
end
