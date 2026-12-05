defmodule Console.AI.RateLimit do
  @moduledoc """
  Long running retry for 429s from llm providers.  Used by workbench runs, where it is better to
  stretch out the duration of a job than fail it because of a throttled token quota.

  Honors the delay requested by response headers (`Retry-After`, or gateway specific rate limit headers
  like Kong's `X-Ai-Ratelimit-*`) when the error carries them, and
  otherwise falls back to jittered exponential backoff.  Retrying is opt-in per process via `enable/0`.
  """
  require Logger

  @key {__MODULE__, :enabled}
  @min_pause :timer.seconds(2)
  @max_pause :timer.minutes(5)
  @max_elapsed :timer.hours(3)

  def enable(), do: Process.put(@key, true)
  def enabled?(), do: Process.get(@key, false) == true

  @doc "Runs `fun`, retrying for as long as it returns a rate limit error (if enabled for this process)"
  def retry(fun, opts \\ []) when is_function(fun, 0) do
    if enabled?(),
      do: loop(fun, 0, System.monotonic_time(:millisecond), opts),
      else: fun.()
  end

  defp loop(fun, attempt, started, opts) do
    case fun.() do
      {:error, err} = res ->
        with true <- rate_limited?(err),
             pause = pause(err, attempt, opts),
             true <- elapsed(started) + pause <= Keyword.get(opts, :max_elapsed, @max_elapsed) do
          Logger.warning "llm provider rate limited, retrying in #{pause}ms (attempt #{attempt + 1})"
          Keyword.get(opts, :sleep, &:timer.sleep/1).(pause)
          loop(fun, attempt + 1, started, opts)
        else
          _ -> res
        end
      res -> res
    end
  end

  defp elapsed(started), do: System.monotonic_time(:millisecond) - started

  @doc """
  Whether an llm error is a rate limit worth waiting out.  A 429 always is, as is any error whose
  response headers show an exhausted rate limit (e.g. Kong's `X-Ai-Ratelimit-*` headers, which a
  gateway may pair with a custom status).  Message text is only consulted when there is no status
  at all, so a known non-429 status is never retried just because its message mentions rate limits.
  """
  def rate_limited?(err) when is_binary(err), do: rate_limited_msg?(err)
  def rate_limited?(%{} = err) do
    status = status(err)
    cond do
      status == 429 -> true
      exhausted?(headers(err)) -> true
      is_integer(status) -> false
      true -> rate_limited_text?(err)
    end
  end
  def rate_limited?(_), do: false

  defp status(err) do
    case Map.get(err, :status) || Map.get(err, :status_code) do
      s when is_integer(s) -> s
      _ -> nil
    end
  end

  defp rate_limited_text?(err) do
    [:reason, :response_body, :cause]
    |> Enum.any?(fn k ->
      case Map.get(err, k) do
        v when is_binary(v) -> rate_limited_msg?(v)
        %{} = v when k in [:reason, :cause] -> rate_limited?(v)
        %{} = v -> rate_limited_msg?(inspect(v))
        _ -> false
      end
    end)
  end

  defp rate_limited_msg?(msg), do: msg =~ ~r/\b429\b|rate.?limit|too many requests|throttl/i

  # a gateway-specific retry-after header (eg X-Ai-Ratelimit-Retry-After) or any limit with nothing remaining
  defp exhausted?(headers) do
    Enum.any?(headers, fn {name, value} ->
      ratelimit?(name) and (String.contains?(name, "retry-after") or (String.contains?(name, "remaining") and value == "0"))
    end)
  end

  defp ratelimit?(name), do: String.contains?(name, "ratelimit")

  @doc "Pause in ms before the next attempt: the gateway's requested delay if present, else exponential backoff, always jittered"
  def pause(err, attempt, opts \\ []) do
    min = Keyword.get(opts, :min_pause, @min_pause)
    max = Keyword.get(opts, :max_pause, @max_pause)

    case retry_after(err) do
      ms when is_integer(ms) -> ms + :rand.uniform(1000)
      _ ->
        base = min(min * Integer.pow(2, min(attempt, 20)), max)
        base + :rand.uniform(max(div(base, 4), 1))
    end
  end

  @doc """
  The delay (in ms) the response headers on an error ask for, or nil.  Explicit Retry-After style headers
  (`Retry-After`, `Retry-After-Ms`, `X-Ai-Ratelimit-Retry-After*`, ...) win, taking the largest if
  several are set.  Otherwise the largest reset of any exhausted limit is used, where a limit is exhausted
  if its matching `remaining` header is 0 or missing, so a limit with headroom never inflates the wait.
  """
  def retry_after(err) do
    headers = Map.new(headers(err))

    explicit =
      Enum.flat_map(headers, fn
        {"retry-after-ms", v} -> List.wrap(parse_ms(v))
        {"retry-after", v} -> List.wrap(parse(v))
        {k, v} -> if ratelimit?(k) and String.contains?(k, "retry-after"), do: List.wrap(parse(v)), else: []
      end)

    resets = fn ->
      Enum.flat_map(headers, fn {k, v} ->
        with true <- ratelimit?(k) and String.contains?(k, "reset"),
             remaining when remaining in [nil, "0"] <- headers[String.replace(k, "reset", "remaining", global: false)] do
          List.wrap(parse(v))
        else
          _ -> []
        end
      end)
    end

    case explicit do
      [_ | _] -> Enum.max(explicit)
      [] -> Enum.max(resets.(), fn -> nil end)
    end
  end

  # header name/value pairs (names downcased, first value only) from any error shape carrying headers
  defp headers(%{} = err) do
    [:headers, :response_headers, :resp_headers]
    |> Enum.flat_map(fn k -> normalize(Map.get(err, k)) end)
    |> Enum.concat(nested(err))
  end
  defp headers(_), do: []

  defp nested(err) do
    [:reason, :response, :error, :cause]
    |> Enum.flat_map(fn k ->
      case Map.get(err, k) do
        %{} = inner -> headers(inner)
        _ -> []
      end
    end)
  end

  defp normalize(h) when is_map(h), do: normalize(Map.to_list(h))
  defp normalize([_ | _] = h) do
    Enum.flat_map(h, fn
      {k, v} ->
        case List.wrap(v) do
          [v | _] when is_binary(v) -> [{String.downcase(to_string(k)), String.trim(v)}]
          _ -> []
        end
      _ -> []
    end)
  end
  defp normalize(_), do: []

  defp parse_ms(v) do
    case Float.parse(v) do
      {ms, ""} when ms >= 0 -> ceil(ms)
      _ -> nil
    end
  end

  # numbers this large can't be delays (1e9s is ~31 years), so they are unix timestamps (eg GitHub's X-RateLimit-Reset)
  @epoch_secs 1.0e9
  @epoch_ms 1.0e12

  # delta seconds ("9", "1.5"), unix timestamps in s or ms, go durations ("6m0s", sent by openai),
  # or HTTP/ISO 8601 dates (sent by anthropic)
  defp parse(v) when is_binary(v) do
    case Float.parse(v) do
      {ms, ""} when ms >= @epoch_ms -> max(ceil(ms) - System.os_time(:millisecond), 0)
      {secs, ""} when secs >= @epoch_secs -> max(ceil(secs * 1000) - System.os_time(:millisecond), 0)
      {secs, ""} when secs >= 0 -> ceil(secs * 1000)
      {_, ""} -> nil
      _ -> parse_duration(v) || parse_date(v)
    end
  end
  defp parse(_), do: nil

  @units %{"ms" => 1, "s" => 1_000, "m" => 60_000, "h" => 3_600_000}

  defp parse_duration(v) do
    if v =~ ~r/^(?:\d+(?:\.\d+)?(?:ms|h|m|s))+$/ do
      Regex.scan(~r/(\d+(?:\.\d+)?)(ms|h|m|s)/, v)
      |> Enum.reduce(0, fn [_, n, unit], acc -> acc + elem(Float.parse(n), 0) * @units[unit] end)
      |> ceil()
    end
  end

  defp parse_date(v) do
    with {:error, _} <- DateTime.from_iso8601(v),
         {:error, _} <- Timex.parse(v, "{RFC1123}") do
      nil
    else
      {:ok, dt, _} -> until(dt)
      {:ok, dt} -> until(Timex.to_datetime(dt))
    end
  end

  defp until(dt), do: max(DateTime.diff(dt, DateTime.utc_now(), :millisecond), 0)
end
