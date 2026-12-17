defmodule Console.AI.Provider.Base do
  alias ReqLLM.{Context, Response, ToolCall, StreamResponse}
  alias Console.AI.{Tool, Stream, RateLimit}
  alias Console.Prom.{Meter, Tokens}

  def select_model(_, model, _) when is_binary(model), do: model
  def select_model(prov, _, type), do: select_model(prov, type)

  def select_model(%{tool_model: tool_model}, :tool) when is_binary(tool_model), do: tool_model
  def select_model(%{tool_model_id: tool_model}, :tool) when is_binary(tool_model), do: tool_model
  def select_model(%{model_id: model}, _) when is_binary(model), do: model
  def select_model(%{model: model}, _), do: model

  def http_options(provider) do
    headers = case Map.get(provider, :headers) do
      [_ | _] = headers -> [headers: Enum.map(headers, &{&1.name, &1.value})]
      _ -> []
    end

    connect = proxy_options(provider)

    case Keyword.merge(headers, connect) do
      [] -> []
      opts -> [req_http_options: opts]
    end
  end

  defp proxy_options(%{proxy: %{enabled: false}}), do: []
  defp proxy_options(%{proxy: %{url: url} = proxy} = provider) when is_binary(url) and url != "" do
    case Map.get(provider, :base_url) || Map.get(provider, :url) || Map.get(provider, :endpoint) do
      target when is_binary(target) -> Console.Utils.HTTP.proxy_options(proxy, target)
      _ -> Console.Utils.HTTP.req_options(proxy: url)
    end
  end
  defp proxy_options(_), do: []

  def chunk_size(model) do
    case ReqLLM.model(model) do
      {:ok, %LLMDB.Model{limits: %{context: context}}} when is_integer(context) -> context
      _ -> 8000
    end
  end

  def base_opts(overrides, opts) do
    Keyword.take(opts, [:usage_callback])
    |> Keyword.merge(overrides)
  end

  def tools(opts) do
    plural = Keyword.get(opts, :plural)
    tools  = Keyword.get(opts, :tools)

    Enum.concat(tools || [], plural || [])
    |> reqllm_tools(deferred_names(opts))
  end

  @doc """
  Options enabling Anthropic's server-side tool search when a request defers any of its tools (`deferred: [name]`). The
  full tool list is still sent, but deferred tools stay out of the prompt until the model searches for them, so the
  tool list is stable across turns (which keeps thinking signatures and the prompt cache valid).
  """
  def tool_search_opts(opts) do
    case deferred_names(opts) do
      [_ | _] -> [tool_search: %{variant: :bm25}]
      _ -> []
    end
  end

  @doc """
  Whether a Claude model supports Anthropic's server-side tool search (Claude 4.5 and later).
  """
  def native_tool_search_model?(model) when is_binary(model) do
    case Regex.run(~r/claude-(?:opus|sonnet|haiku)-(\d+)(?:-(\d)(?=\D|$))?/, model) do
      [_, major | rest] ->
        major = String.to_integer(major)
        minor = case rest do
          [m] when m != "" -> String.to_integer(m)
          _ -> 0
        end
        major > 4 or (major == 4 and minor >= 5)
      _ -> false
    end
  end
  def native_tool_search_model?(_), do: false

  defp deferred_names(opts) do
    case Keyword.get(opts, :deferred) do
      %MapSet{} = set -> MapSet.to_list(set)
      names when is_list(names) -> names
      _ -> []
    end
  end

  def generate_text(messages, model, %Stream{} = s, opts) do
    {callback, opts} = Keyword.pop(opts, :usage_callback)
    fingerprint = tools_fingerprint(opts)
    with {:ok, model} <- model(model),
         messages = strip_stale_thinking(messages, model, fingerprint),
         opts = default_effort(opts, model),
         {:ok, result} <- RateLimit.retry(fn -> thinking_fallback(messages, model, &stream_result(model, &1, s, opts)) end) do
      result = stamp_fingerprint(result, fingerprint)
      Stream.offset(1)
      usage_callback(result, callback, billing_target(model, opts))
      {:ok, result}
    end
  end

  def generate_text(messages, model, _, opts) do
    {callback, opts} = Keyword.pop(opts, :usage_callback)
    fingerprint = tools_fingerprint(opts)
    with {:ok, model} <- model(model),
         messages = strip_stale_thinking(messages, model, fingerprint),
         opts = default_effort(opts, model),
         {:ok, result} <- RateLimit.retry(fn -> thinking_fallback(messages, model, &ReqLLM.generate_text(model, &1, opts)) end) do
      result = stamp_fingerprint(result, fingerprint)
      usage_callback(result, callback, billing_target(model, opts))
      {:ok, result}
    end
  end

  @doc """
  Generates embeddings like `ReqLLM.embed/3`, metering their token usage for billing against the provider, model and
  base url the request was actually sent to, the same as completions.
  """
  def embed(model, input, opts) do
    with {:ok, model} <- model(model) do
      case ReqLLM.embed(model, input, Keyword.put(opts, :return_usage, true)) do
        {:ok, %{embedding: embeddings} = result} ->
          meter_embedding(model, Map.get(result, :usage), opts)
          {:ok, embeddings}
        {:ok, embeddings} when is_list(embeddings) -> {:ok, embeddings}
        error -> error
      end
    end
  end

  defp meter_embedding(%LLMDB.Model{} = model, %{} = usage, opts) do
    {provider, base_url} = billing_target(model, opts)
    %{input_tokens: input} = ReqLLM.Usage.normalize(usage)
    Console.AI.Billing.record_request(%{input_tokens: input, output_tokens: 0}, provider, embedding_model_id(model), base_url)
  end
  defp meter_embedding(_, _, _), do: :ok

  defp embedding_model_id(%LLMDB.Model{} = model), do: Map.get(model, :id) || Map.get(model, :model)

  @fingerprint_key "console_tools_fingerprint"

  @doc """
  Anthropic binds each thinking block's signature to the request prefix it was generated under, and rejects a replayed
  block with a 400 once that prefix changes (`Invalid signature in thinking block ... The tools list differs`). Our
  agent loops change their tool list between turns (tool search enabling tools, workbench activities adding subagents).

  To keep as much reasoning as possible, each assistant message is stamped with a fingerprint of the tools it was
  generated with, and only thinking from messages whose fingerprint differs from the current request is dropped. This
  is only done for Claude models with adaptive thinking, where replaying earlier thinking is optional.
  """
  def strip_stale_thinking(%Context{messages: messages} = context, %LLMDB.Model{} = model, fingerprint) do
    if claude_adaptive?(model),
      do: %{context | messages: Enum.map(messages, &strip_thinking(&1, fingerprint))},
      else: context
  end
  def strip_stale_thinking(messages, _, _), do: messages

  @doc """
  A stable hash of the tools a request is sent with, to tell which assistant turns were generated under the same tools.
  """
  def tools_fingerprint(opts) do
    Keyword.get(opts, :tools, [])
    |> Enum.map(fn
      %ReqLLM.Tool{name: n, description: d, parameter_schema: s} -> {n, d, s}
      other -> other
    end)
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Elixir.Base.url_encode64(padding: false)
  end

  # A safety net for prefix changes the fingerprint doesn't cover (system prompt, compacted history): if the api still
  # rejects a thinking signature, retry once without any replayed thinking.
  defp thinking_fallback(%Context{} = context, %LLMDB.Model{} = model, fun) do
    case fun.(context) do
      {:error, error} = err ->
        stripped = %{context | messages: Enum.map(context.messages, &strip_thinking(&1, nil))}
        if claude?(model) and stripped != context and thinking_signature_error?(error),
          do: fun.(stripped),
          else: err
      res -> res
    end
  end
  defp thinking_fallback(messages, _, fun), do: fun.(messages)

  @doc false
  def thinking_signature_error?(error) do
    msg = case error do
      %{reason: reason} when is_binary(reason) -> reason
      %{response_body: body} when is_binary(body) -> body
      other -> inspect(other)
    end
    String.contains?(msg, "signature") and String.contains?(msg, "thinking")
  end

  defp stamp_fingerprint(%Response{message: message, context: context} = resp, fingerprint) do
    %{resp | message: stamp_message(message, fingerprint), context: stamp_last(context, message, fingerprint)}
  end
  defp stamp_fingerprint(resp, _), do: resp

  defp stamp_last(%Context{messages: [_ | _] = messages} = context, %ReqLLM.Message{} = message, fingerprint) do
    case List.last(messages) do
      ^message -> %{context | messages: List.replace_at(messages, -1, stamp_message(message, fingerprint))}
      _ -> context
    end
  end
  defp stamp_last(context, _, _), do: context

  defp stamp_message(%ReqLLM.Message{role: :assistant, metadata: meta} = msg, fingerprint),
    do: %{msg | metadata: Map.put(meta || %{}, @fingerprint_key, fingerprint)}
  defp stamp_message(msg, _), do: msg

  defp claude?(%LLMDB.Model{provider: provider, id: id}),
    do: provider in [:anthropic, :amazon_bedrock] and is_binary(id) and String.contains?(id, "claude")

  defp claude_adaptive?(model), do: claude?(model) and ReqLLM.ModelHelpers.adaptive_thinking_required?(model)

  # claude models with adaptive thinking default to medium effort, rather than each model's own api default (eg high
  # on sonnet 5.5).  Older claude models are left alone, since any effort there turns on budgeted thinking.
  @doc false
  def default_effort(opts, model) do
    if claude_adaptive?(model),
      do: Keyword.put_new(opts, :reasoning_effort, :medium),
      else: opts
  end

  defp strip_thinking(%ReqLLM.Message{role: :assistant, content: content} = msg, fingerprint) when is_list(content) do
    case msg.metadata do
      %{@fingerprint_key => ^fingerprint} when is_binary(fingerprint) -> msg
      _ -> %{msg | reasoning_details: nil, content: Enum.reject(content, &thinking_part?/1)}
    end
  end
  defp strip_thinking(msg, _), do: msg

  # thinking after a server tool block (e.g. tool search) is kept in place as a raw provider block
  defp thinking_part?(%ReqLLM.Message.ContentPart{type: :thinking}), do: true
  defp thinking_part?(%ReqLLM.Message.ContentPart{type: :provider_block, data: %{"type" => t}})
    when t in ~w(thinking redacted_thinking), do: true
  defp thinking_part?(_), do: false

  defp stream_result(model, messages, s, opts) do
    with {:ok, stream} <- stream_retrier(model, messages, opts),
      do: StreamResponse.process_stream(stream, Stream.stream_options(s))
  end

  def reqllm_messages(%Context{} = context), do: context
  def reqllm_messages(messages) when is_list(messages) do
    Enum.flat_map(messages, fn
      {:system, content} -> [Context.system(content)]
      {:user, content} -> [Context.user(content)]
      {:assistant, content} -> [Context.assistant(content)]
      {:tool, content, %{call_id: id, name: name, arguments: args}} when is_binary(content) ->
        id = tid(id)
        [Context.assistant("", tool_calls: [ToolCall.new(id, name, Jason.encode!(args))]), Context.tool_result(id, content)]
      {:tool, content, %{call_id: id, name: name, arguments: args}} ->
        id = tid(id)
        [Context.assistant("", tool_calls: [ToolCall.new(id, name, Jason.encode!(args))]), Context.tool_result(id, Poison.encode!(content))]
      {:tool, content} when is_binary(content) -> [Context.tool_result("unknown", content)]
      {:tool, content} -> [Context.tool_result("unknown", Poison.encode!(content))]
    end)
    |> Context.new()
  end

  defp usage_callback(result, callback, target) when is_function(callback, 1) do
    meter(result, target)

    case Response.usage(result) do
      %{} = usage -> callback.(usage)
      _ -> :ok
    end
  end
  defp usage_callback(result, _, target), do: meter(result, target)

  defp meter(%Response{model: model} = result, {provider, base_url}) do
    Meter.incr_tokens(result)
    usage = Response.usage(result)
    Tokens.record(usage, %{source: "console", model: model})
    Console.AI.Billing.record_request(usage, provider, model, base_url)
  end

  # the provider and base url this request was actually sent to, so billing only charges requests that went to
  # Plural's ai proxy, rather than guessing from the default provider
  defp billing_target(%LLMDB.Model{provider: provider} = model, opts),
    do: {provider, opts[:base_url] || Map.get(model, :base_url)}
  defp billing_target(_, opts), do: {nil, opts[:base_url]}

  defp tid(id) when is_binary(id), do: id
  defp tid(_id), do: Ecto.UUID.generate()

  def reqllm_tools(tools, deferred \\ []) do
    deferred = MapSet.new(deferred)

    Enum.map(tools, fn
      %Console.AI.MCP.Tool{name: name, description: description, input_schema: schema} ->
        ReqLLM.Tool.new!(
          name: name,
          description: description,
          parameter_schema: schema,
          callback: {__MODULE__, :noop},
          provider_options: defer_opts(name, deferred)
        )
      tool when is_struct(tool) or is_atom(tool) ->
        name = Tool.name(tool)
        ReqLLM.Tool.new!(
          name: name,
          description: Tool.description(tool),
          parameter_schema: Tool.json_schema(tool),
          callback: {__MODULE__, :noop},
          provider_options: defer_opts(name, deferred)
        )
    end)
  end

  defp defer_opts(name, deferred) do
    if MapSet.member?(deferred, name),
      do: [anthropic: [defer_loading: true]],
      else: []
  end

  def reqllm_result(val, simple \\ Console.AI.Provider.simple_errors?())
  def reqllm_result({:ok, %Response{} = resp}, _) do
    case {Response.text(resp), Response.tool_calls(resp)} do
      {text, [_ | _] = tools} -> {:ok, text, Enum.map(tools, &to_tool/1)}
      {text, _} when is_binary(text) -> {:ok, text}
      {_, _} -> {:error, "no text or tool results in response"}
    end
  end
  def reqllm_result({:error, error}, true) when is_binary(error), do: {:error, error}
  def reqllm_result({:error, %ReqLLM.Error.API.Stream{reason: reason}}, true) when is_binary(reason), do: {:error, reason}
  def reqllm_result({:error, %ReqLLM.Error.API.Stream{reason: reason}}, true) when is_map(reason), do: {:error, "internal http error: #{reason}"}
  def reqllm_result({:error, %ReqLLM.Error.API.Request{reason: reason}}, true), do: {:error, "internal http error: #{inspect(reason)}"}
  def reqllm_result({:error, error}, true), do: {:error, "unknown ai request error: #{inspect(error)}"}
  def reqllm_result(pass, _), do: pass

  def noop(_), do: {:ok, "ignore"}

  def tool_calls({:ok, _, [_ | _] = calls}), do: {:ok, calls}
  def tool_calls({:ok, binary, _}), do: {:error, "no tool calls in response, got: #{binary}"}
  def tool_calls({:ok, binary}), do: {:error, "no tool calls in response, got: #{binary}"}
  def tool_calls(err), do: err

  defp model(name) when is_binary(name), do: ReqLLM.model(name)
  defp model(%LLMDB.Model{} = model), do: {:ok, model}
  defp model(model), do: {:error, "invalid model: #{inspect(model)}"}

  def to_tool(%ToolCall{id: id, function: %{name: name, arguments: args}}) do
    case JSON.decode(args) do
      {:ok, args} -> %Tool{id: id, name: name, arguments: args}
      _ -> %Tool{id: id, name: name, arguments: %{}}
    end
  end

  defp stream_retrier(model, messages, opts, retries \\ 0)
  defp stream_retrier(model, messages, opts, retries) when retries < 2 do
    case ReqLLM.stream_text(model, messages, opts) do
      {:ok, stream} -> {:ok, stream}
      {:error, %Mint.TransportError{reason: e}} when e in ~w(timeout closed econnrefused)a ->
        :timer.sleep(10 + :rand.uniform(10))
        stream_retrier(model, messages, opts, retries + 1)
      err -> err
    end
  end
end
