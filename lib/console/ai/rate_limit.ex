defmodule Console.AI.RateLimit do
  @moduledoc """
  Long running retry for 429s from llm providers.  Used by workbench runs, where it is better to
  stretch out the duration of a job than fail it because of a throttled token quota.

  Honors `Retry-After` (delta-seconds or HTTP-date) when the error carries response headers, and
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
          Logger.warning "llm provider rate limited (429), retrying in #{pause}ms (attempt #{attempt + 1})"
          Keyword.get(opts, :sleep, &:timer.sleep/1).(pause)
          loop(fun, attempt + 1, started, opts)
        else
          _ -> res
        end
      res -> res
    end
  end

  defp elapsed(started), do: System.monotonic_time(:millisecond) - started

  def rate_limited?(%{status: 429}), do: true
  def rate_limited?(%{status_code: 429}), do: true
  def rate_limited?(%{reason: %{status: 429}}), do: true
  def rate_limited?(%{reason: reason}) when is_binary(reason), do: rate_limited_msg?(reason)
  def rate_limited?(%{reason: reason}) when is_map(reason), do: rate_limited?(reason)
  def rate_limited?(%{response_body: body}) when is_binary(body), do: rate_limited_msg?(body)
  def rate_limited?(err) when is_binary(err), do: rate_limited_msg?(err)
  def rate_limited?(_), do: false

  defp rate_limited_msg?(msg), do: msg =~ ~r/\b429\b|rate.?limit|too many requests|throttl/i

  @doc "Pause in ms before the next attempt: Retry-After if present, else exponential backoff, always jittered"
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

  @doc "Parses a Retry-After header off an error (any shape carrying headers), returning ms or nil"
  def retry_after(err) do
    err
    |> headers()
    |> Enum.find_value(fn {k, v} ->
      if String.downcase(to_string(k)) == "retry-after", do: parse(List.wrap(v) |> List.first())
    end)
  end

  defp headers(%{} = err) do
    [:headers, :response_headers, :resp_headers]
    |> Enum.flat_map(fn k -> normalize(Map.get(err, k)) end)
    |> Enum.concat(nested(err))
  end
  defp headers(_), do: []

  defp nested(err) do
    [:reason, :response, :error]
    |> Enum.flat_map(fn k ->
      case Map.get(err, k) do
        %{} = inner -> headers(inner)
        _ -> []
      end
    end)
  end

  defp normalize(h) when is_map(h), do: Map.to_list(h)
  defp normalize([_ | _] = h), do: Enum.filter(h, &match?({_, _}, &1))
  defp normalize(_), do: []

  defp parse(v) when is_binary(v) do
    v = String.trim(v)
    case Float.parse(v) do
      {secs, ""} when secs >= 0 -> ceil(secs * 1000)
      _ -> parse_date(v)
    end
  end
  defp parse(_), do: nil

  defp parse_date(v) do
    with {:ok, dt} <- Timex.parse(v, "{RFC1123}") do
      max(DateTime.diff(Timex.to_datetime(dt), DateTime.utc_now(), :millisecond), 0)
    else
      _ -> nil
    end
  end
end
