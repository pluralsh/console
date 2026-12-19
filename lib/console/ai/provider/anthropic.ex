defmodule Console.AI.Anthropic do
  @moduledoc """
  Implements our basic llm behaviour against the Anthropic api
  """
  @behaviour Console.AI.Provider
  import Console.AI.Provider.Base
  alias Console.AI.{Stream}

  require Logger

  defstruct [
    :access_key,
    :model,
    :tool_model,
    :stream,
    :full_url,
    :base_url,
    :proxy,
    body: %{}
  ]

  def defaults(), do: Console.AI.Provider.model_defaults(:anthropic)

  @type t :: %__MODULE__{}

  def new(opts) do
    model_defaults = defaults()
    %__MODULE__{
      access_key: opts.access_token,
      model: opts.model || model_defaults[:model],
      tool_model: opts.tool_model || model_defaults[:tool_model],
      full_url: Map.get(opts, :full_url),
      base_url: normalize_base_url(Map.get(opts, :base_url)),
      proxy: Map.get(opts, :proxy),
      body: Map.get(opts, :body, %{}),
      stream: Stream.stream()
    }
  end

  def proxy(_), do: {:error, "anthropic proxy not implemented"}

  @spec completion(t(), Console.AI.Provider.context(), keyword) :: Console.AI.Provider.reqllm_completion_result()
  def completion(%__MODULE__{} = anthropic, messages, opts) do
    messages
    |> reqllm_messages()
    |> generate_text("anthropic:#{select_model(anthropic, opts[:model], opts[:client])}", anthropic.stream, base_opts(provider_options(anthropic) ++ tool_search_opts(opts) ++ [tools: tools(opts)], opts))
  end

  @doc """
  Whether requests with these options can use Anthropic's server-side tool search
  """
  def tool_search?(%__MODULE__{} = anthropic, opts),
    do: native_tool_search_model?(select_model(anthropic, opts[:model], opts[:client]))

  @spec tool_call(t(), Console.AI.Provider.history, [atom], keyword) :: {:ok, binary} | {:ok, [Console.AI.Tool.t]} | Console.error
  def tool_call(%__MODULE__{} = anthropic, messages, tools, opts) do
    messages
    |> reqllm_messages()
    |> generate_text("anthropic:#{select_model(anthropic, opts[:model], opts[:client] || :tool)}", anthropic.stream, base_opts(provider_options(anthropic) ++ [tools: reqllm_tools(tools)], opts))
    |> reqllm_result()
    |> tool_calls()
  end

  def context_window(%__MODULE__{model: model}) do
    case LLMDB.model("anthropic:#{model}") do
      {:ok, %LLMDB.Model{limits: %{context: context}}} when is_integer(context) -> context
      _ -> 256_000
    end
  end

  def embeddings(_, _), do: {:error, "embedding not implemented for this provider"}

  def tools?(), do: true

  def provider_options(%__MODULE__{} = anthropic) do
    Enum.filter([base_url: anthropic.base_url, api_key: anthropic.access_key] ++ http_options(anthropic), fn {_, v} -> not is_nil(v) end)
  end

  # ReqLLM appends /v1/messages itself, so accept urls with or without the /v1 suffix
  defp normalize_base_url(url) when is_binary(url) do
    case String.trim(url) |> String.trim_trailing("/") |> String.replace_suffix("/v1", "") do
      "" -> nil
      url -> url
    end
  end
  defp normalize_base_url(_), do: nil
end
