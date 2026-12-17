defmodule Console.AI.Provider do
  use Nebulex.Caching
  import Console.Services.Base, only: [ok: 1]
  import Console.GraphQl.Helpers, only: [resolve_changeset: 1]
  alias Console.Deployments.Settings
  alias Console.Schema.{DeploymentSettings, DeploymentSettings.AI}
  alias Console.AI.Provider.Base
  alias Console.AI.{OpenAI, Anthropic, Ollama, Azure, Bedrock, Vertex, XAI, Nexus, Tool, Billing}
  alias ReqLLM.Context

  @type sender :: :system | :user | :assistant
  @type error :: Console.error
  @type tool :: %{call_id: binary, name: binary, arguments: map}
  @type message :: {sender, binary} | {:tool, binary, tool}
  @type history :: [message]
  @type context :: history | Context.t()
  @type tool_result :: [Tool.t]
  @type completion_result :: {:ok, binary} | {:ok, binary, [Tool.t]} | Console.error
  @type reqllm_completion_result :: {:ok, ReqLLM.Response.t()} | Console.error

  @default_context_window 128_000 * 4
  @local_cache Console.conf(:local_cache)

  @providers ~w(openai openai_compatible xai anthropic ollama azure bedrock vertex nexus)a
  @model_default_providers ~w(openai openai_compatible xai anthropic ollama azure bedrock vertex)a

  @preface {:system, """
  You're a seasoned devops engineer with experience in Kubernetes, GitOps and Infrastructure As Code, and need to
  give a concise but clear explanation of issues in your companies kubernetes infrastructure.  The user is not necessarily
  an expert in the domain, so assume they're not familiar with the terminology and provide a clear explanation of the issue.

  In addition, here are some guidelines for Plural-specific apis and toolchains that might be worth knowing:

  1. Almost all kubernetes resources in the group deployments.plural.sh are meant to be deployeed on a management cluster, not workload clusters.
  2. Terraform should be managed via Plural stacks, and they are usually instantiated via an InfrastructureStack crd.  This guarantees a gitops flow.
  3. All Plural resources should also be managed via gitops, leveraging ServiceDeployment or GlobalService crds to provision resources in kubernetes.

  - Use Markdown formatting (e.g., `inline code`, ```code fences```, lists, tables).
  - When using markdown in assistant messages, use backticks to format file, directory, function, and class names.
  """}

  @summary """
  You're a seasoned devops engineer with experience in Kubernetes, GitOps and Infrastructure as Code.  The following is a detailed explanation of how to debug an issue in a user's kubernetes or cloud infrastructure.
  Please provide a brief, easily digestable summary. The whole summary should be two sentences. Summarize the problem in a single sentence, then explain the solution at a high level in a single sentence.

  - Use Markdown formatting (e.g., `inline code`, ```code fences```, lists, tables).
  - When using markdown in assistant messages, use backticks to format file, directory, function, and class names.
  """

  @callback defaults() :: map

  @callback completion(struct, context, keyword) :: reqllm_completion_result

  @callback tool_call(struct, history, [atom], keyword) :: {:ok, binary | tool_result} | error

  @callback embeddings(struct, binary) :: {:ok, [{binary, [float]}]} | error

  @callback tools?() :: boolean

  @callback context_window(struct) :: integer

  @callback proxy(struct) :: {:ok, Console.AI.Proxy.t()} | error

  def model_defaults(provider), do: Console.conf(:ai_defaults)[provider] || %{}

  def model_defaults() do
    Enum.map(@model_default_providers, fn provider ->
      case model_defaults(provider) do
        %{} = defaults -> Map.put(defaults, :provider, provider)
        _ -> nil
      end
    end)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  Built-in system prompts
  """
  @spec system(:summary | :default) :: binary
  def system(type \\ :default)
  def system(:summary), do: @summary
  def system(_), do: elem(@preface, 1)

  def enabled?() do
    case Settings.cached() do
      %DeploymentSettings{ai: %{enabled: true}} -> true
      _ -> false
    end
  end

  def tools?() do
    Settings.cached()
    |> tool_client()
    |> case do
      {:ok, %mod{}} -> mod.tools?()
      _ -> false
    end
  end

  @decorate cacheable(cache: @local_cache, key: {:context_window, client}, ttl: :timer.minutes(30))
  def context_window(client \\ :default)
  def context_window(client) do
    Settings.cached()
    |> client(client)
    |> case do
      {:ok, %mod{} = client} -> mod.context_window(client)
      _ -> @default_context_window
    end
  end

  def proxy() do
    settings = Settings.cached()
    with {:ok, %mod{} = client} <- client(settings, :default),
      do: mod.proxy(client)
  end

  def completion(history, opts \\ []) do
    history
    |> reqllm_completion(opts)
    |> Base.reqllm_result()
  end

  def reqllm_completion(context, opts \\ [])
  def reqllm_completion([_ | _] = history, opts) do
    settings = Settings.cached()
    with {:ok, %mod{} = client} <- client(settings, opts[:client]),
      do: mod.completion(client, add_preface(history, opts), opts)
  end
  def reqllm_completion(%Context{messages: [_ | _]} = context, opts) do
    settings = Settings.cached()
    with {:ok, %mod{} = client} <- client(settings, opts[:client]),
      do: mod.completion(client, add_preface(context, opts), opts)
  end

  @doc """
  Whether the client these options resolve to supports Anthropic's server-side tool search, so callers can defer
  tools (`deferred: [name]`) instead of changing the tool list between turns.
  """
  @spec native_tool_search?(keyword) :: boolean
  def native_tool_search?(opts \\ []) do
    with {:ok, %mod{} = client} <- select_client(Settings.cached(), opts[:client]),
         true <- function_exported?(mod, :tool_search?, 2) do
      mod.tool_search?(client, opts)
    else
      _ -> false
    end
  end

  def tool_call([_ | _] = history, tools, opts \\ []) do
    settings = Settings.cached()
    with {:ok, %mod{} = client} <- client(settings, opts[:client] || :tool),
         {:ok, result} <- mod.tool_call(client, add_preface(history, opts), tools, opts),
      do: handle_tool_calls(result, tools)
  end

  def simple_tool_call([_ | _] = history, tool, opts \\ []) when is_struct(tool) or is_atom(tool) do
    name = Tool.name(tool)
    case tool_call(history, [tool], opts) do
      {:ok, [%{^name => %{result: result}} | _]} -> {:ok, result}
      {:ok, [%{^name => %{error: error}} | _]} -> {:error, error}
      {:ok, _} -> {:error, "unexpected tool call result for #{name}"}
      error -> error
    end
  end

  @doc """
  Generates embeddings for the given text.

  If Nexus is configured in DeploymentSettings (ai.nexus.url is set), it will be used.
  Otherwise, falls back to the configured embedding provider.

  Options (only used when Nexus is not configured):
  - `:client` - Which client to use (`:embedding` by default, uses embedding_provider if set)
  """
  def embeddings(text, opts \\ []) do
    settings = Settings.cached()
    with {:ok, %mod{} = client} <- client(settings, opts[:client] || :embedding),
      do: mod.embeddings(client, text)
  end

  def summary(text), do: completion([{:user, text}], preface: @summary)

  def defaults(:openai), do: OpenAI.defaults()
  def defaults(:xai), do: XAI.defaults()
  def defaults(:anthropic), do: Anthropic.defaults()
  def defaults(:ollama), do: Ollama.defaults()
  def defaults(:azure), do: Azure.defaults()
  def defaults(:bedrock), do: Bedrock.defaults()
  def defaults(:vertex), do: Vertex.defaults()
  def defaults(:nexus), do: Nexus.defaults()

  def simple_errors?() do
    case Process.get({__MODULE__, :simple_errors}) do
      nil -> true
      val -> val
    end
  end

  def external_errors() do
    Console.AI.RateLimit.enable()
    Process.put({__MODULE__, :simple_errors}, false)
  end

  defp embedding_client(%DeploymentSettings{ai: %AI{embedding_provider: p}} = settings) when not is_nil(p),
    do: client(put_in(settings.ai.provider, p))
  defp embedding_client(settings), do: client(settings)

  defp tool_client(%DeploymentSettings{ai: %AI{tool_provider: p}} = settings) when not is_nil(p),
    do: client(put_in(settings.ai.provider, p))
  defp tool_client(settings), do: client(settings)

  # every llm call resolves its client here, so it's where Plural Cloud usage cutoffs are enforced.  Only clients
  # spending Plural's tokens are refused, so a customer's own credentials keep working while cut off.
  defp client(settings, which) do
    with {:ok, client} <- select_client(settings, which),
         :ok <- Billing.allowed(client),
      do: {:ok, client}
  end

  defp select_client(settings, :tool), do: tool_client(settings)
  defp select_client(settings, :embedding), do: embedding_client(settings)
  defp select_client(settings, provider) when provider in @providers,
    do: client(put_in(settings.ai.provider, provider))
  defp select_client(settings, _), do: client(settings)

  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :openai, openai: %{} = openai}}),
    do: {:ok, OpenAI.new(openai)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :openai_compatible, openai_compatible: %{} = openai}}),
    do: {:ok, OpenAI.new(openai)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :xai, xai: %{} = xai}}),
    do: {:ok, XAI.new(xai)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :anthropic, anthropic: %{} = anthropic}}),
    do: {:ok, Anthropic.new(anthropic)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :ollama, ollama: %{} = ollama}}),
    do: {:ok, Ollama.new(ollama)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :azure, azure: %{} = azure}}),
    do: {:ok, Azure.new(azure)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :bedrock, bedrock: %{} = bedrock}}),
    do: {:ok, Bedrock.new(bedrock)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :vertex, vertex: %{} = vertex}}),
    do: {:ok, Vertex.new(vertex)}
  defp client(%DeploymentSettings{ai: %AI{enabled: true, provider: :nexus, nexus: %{url: url} = nexus}}) when is_binary(url),
    do: {:ok, Nexus.new(nexus)}
  defp client(_), do: {:error, "ai not enabled for this Plural Console instance"}

  defp handle_tool_calls([arg | _] = calls, tools) when is_map(arg) do
    tools_by_name = Map.new(tools, & {Tool.name(&1), &1})
    Enum.filter(calls, & Map.get(tools_by_name, &1.name))
    |> Enum.map(fn %Tool{name: n, arguments: args} ->
      tool = tools_by_name[n]
      tool_name = Tool.name(tool)
      with {:ok, struct} <- Tool.validate(tool, args),
           {:ok, result} <- Tool.implement(tool, struct) do
        %{tool_name => %{result: result}}
      else
        {:error, res} when is_binary(res) -> %{tool_name => %{error: res}}
        {:error, %Ecto.Changeset{} = cs} -> %{tool_name => %{error: Enum.join(resolve_changeset(cs), ". ")}}
        {:error, [r | _] = errs} when is_binary(r) ->
          %{tool_name => %{error: Enum.join(errs, "\n")}}
        err -> raise ArgumentError, message: "unknown tool error: #{inspect(err)}"
      end
    end)
    |> ok()
  end
  defp handle_tool_calls(res, _) when is_binary(res), do: {:ok, res}

  defp add_preface(history, opts) when is_list(history) do
    case opts[:preface] do
      val when is_binary(val) -> [{:system, val} | history]
      :ignore -> history
      _ -> [@preface | history]
    end
  end
  defp add_preface(%Context{} = context, opts) do
    case opts[:preface] do
      val when is_binary(val) -> Context.prepend(context, Context.system(val))
      :ignore -> context
      _ -> Context.prepend(context, Context.system(elem(@preface, 1)))
    end
  end
end
