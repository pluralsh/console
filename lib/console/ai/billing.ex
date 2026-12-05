defmodule Console.AI.Billing do
  @moduledoc """
  Usage based billing for llm token spend on Plural Cloud.

  Tokens are only billable on a cloud console, and only for requests that actually went to Plural's ai proxy, so a
  console mixing proxied providers with its own credentials (eg a separate tool provider) is only charged for the
  proxied ones.  They're metered where they leave Plural: Console's own llm calls (`Console.AI.Provider.Base`, judged
  by the base url each request was sent to) and every request served by nexus, which reports its usage per provider
  over grpc since its api can be hit directly (judged by that provider's configured base url).  Agent runs and
  devboxes reach the proxy through nexus, so their self-reported usage isn't billed.

  Usage is normalized per model into credits benchmarked on a single model (see `Console.AI.Billing.Pricing`), and
  buffered per node in `Console.AI.Billing.Buffer`, which periodically flushes whole units of 1m credits per line item
  (input, output and reasoning) to the Plural api, keeping the remainder for the next flush.

  Plural marks an account as cut off when it exhausts its trial usage without enabling billing, or stays delinquent
  past its grace period.  We pick that up on the account poll in `Console.Features`, and refuse llm calls until it's
  resolved.
  """
  alias Console.Deployments.Settings
  alias Console.Schema.DeploymentSettings
  alias Console.Plural.Account
  alias Console.AI.Billing.{Buffer, Pricing}

  @proxiable ~w(openai anthropic openai_compatible xai)a
  @bifrost_providers %{
    "openai" => :openai,
    "anthropic" => :anthropic,
    "openai-compatible" => :openai_compatible,
    "openai_compatible" => :openai_compatible,
    "xai" => :xai
  }

  # cluster-wide, so a retried report is ignored whichever console replica it lands on
  @dedupe_cache Console.Cache
  @dedupe_ttl :timer.hours(6)

  @trial_error "your Plural account has used up its trial ai usage, enable billing to continue using ai"
  @delinquent_error "your Plural account has unpaid invoices, update your payment method to continue using ai"

  @doc """
  Why ai usage is refused for a cut off account
  """
  @spec cutoff_error(Account.t | nil) :: binary
  def cutoff_error(%Account{delinquentAt: at}) when is_binary(at), do: @delinquent_error
  def cutoff_error(_), do: @trial_error

  @doc """
  Whether any llm usage on this console is billed through Plural, ie it's a cloud console with at least one ai
  provider still routed through Plural's ai proxy
  """
  @spec billable?() :: boolean
  def billable?(), do: Console.cloud?() && proxied?(Settings.cached())

  @doc """
  Whether usage served by the given provider (a console provider atom or a nexus/bifrost provider name) is billed
  through Plural, ie that provider's config is routed through Plural's ai proxy
  """
  @spec billable?(atom | binary | nil) :: boolean
  def billable?(provider), do: Console.cloud?() && proxied?(Settings.cached(), provider)

  @doc """
  Whether the ai settings route any provider's llm requests through Plural's ai proxy
  """
  @spec proxied?(DeploymentSettings.t | nil) :: boolean
  def proxied?(%DeploymentSettings{ai: %{enabled: true}} = settings),
    do: Enum.any?(@proxiable, &proxied?(settings, &1))
  def proxied?(_), do: false

  @doc """
  Whether the given provider's config routes its llm requests through Plural's ai proxy
  """
  @spec proxied?(DeploymentSettings.t | nil, atom | binary | nil) :: boolean
  def proxied?(%DeploymentSettings{ai: %{enabled: true} = ai}, provider) do
    with p when is_atom(p) and not is_nil(p) <- settings_key(provider),
         %{base_url: url} <- Map.get(ai, p) do
      proxy_url?(url)
    else
      _ -> false
    end
  end
  def proxied?(_, _), do: false

  @doc """
  Whether a base url points at Plural's ai proxy
  """
  @spec proxy_url?(binary | nil) :: boolean
  def proxy_url?(url) when is_binary(url), do: String.starts_with?(url, Console.conf(:ai_proxy_url))
  def proxy_url?(_), do: false

  # maps console provider atoms and nexus (bifrost) provider names onto the deployment settings' provider configs.
  # Providers without a base url (bedrock, vertex, azure) can never route through the proxy, so are left unmapped.
  defp settings_key(p) when p in @proxiable, do: p
  defp settings_key(p) when is_binary(p), do: Map.get(@bifrost_providers, p)
  defp settings_key(_), do: nil

  @doc """
  Records the tokens of a single llm call made by Console itself.  It's only billed when the request actually went
  to Plural's ai proxy, judged by the base url it was sent to, so calls made with a customer's own credentials (eg a
  separately configured tool or embedding provider) are never charged.
  """
  @spec record_request(map | nil, atom | binary | nil, binary | nil, binary | nil) :: :ok
  def record_request(%{} = usage, provider, model, base_url) do
    with true <- Console.cloud?() && proxy_url?(base_url),
      do: buffer(usage, provider, model)
    :ok
  end
  def record_request(_, _, _, _), do: :ok

  @doc """
  Records token usage reported by nexus for a provider and model.  It's billed only if that provider is routed
  through Plural's ai proxy.  Usage is normalized into benchmark credits per line item (see
  `Console.AI.Billing.Pricing`) and buffered for the next flush to Plural.
  """
  @spec record(map | nil, atom | binary | nil, binary | nil) :: :ok
  def record(%{} = usage, provider, model) do
    with true <- billable?(provider),
      do: buffer(usage, provider, model)
    :ok
  end
  def record(_, _, _), do: :ok

  defp buffer(usage, provider, model) do
    case Pricing.normalize(provider, model, usage) do
      %{input: i, output: o, reasoning: r} when i > 0 or o > 0 or r > 0 -> Buffer.add(i, o, r)
      _ -> :ok
    end
  end

  @doc """
  Records a nexus usage report, ignoring report ids that have already been recorded, since nexus retries a report
  whose acknowledgement it never saw.  Reports without an id (older nexus versions) are always recorded.
  """
  @spec record_report(binary | nil, [{map, binary, binary}]) :: :ok
  def record_report(id, usages) do
    if first_delivery?(id),
      do: Enum.each(usages, fn {usage, provider, model} -> record(usage, provider, model) end)
    :ok
  end

  defp first_delivery?(id) when is_binary(id) and byte_size(id) > 0,
    do: @dedupe_cache.put_new({:ai_usage_report, id}, true, ttl: @dedupe_ttl)
  defp first_delivery?(_), do: true

  @doc """
  Whether Plural has cut off this console's ai usage for exhausting its trial
  """
  @spec cutoff?() :: boolean
  def cutoff?(), do: match?({:error, _}, allowed())

  @doc """
  Whether ai usage is allowed, or why it's refused.  Plural cuts off an account's ai usage when it exhausts its trial
  usage without enabling billing, or when it stays delinquent past its grace period.
  """
  @spec allowed() :: :ok | Console.error
  def allowed() do
    case billable?() do
      true -> check_cutoff()
      _ -> :ok
    end
  end

  @doc """
  Whether a call through the given provider client is allowed.  Only clients that spend Plural's tokens are refused
  on cutoff: those sent straight to Plural's ai proxy, and nexus, which may route to it.  Clients using a customer's
  own credentials keep working.
  """
  @spec allowed(struct) :: :ok | Console.error
  def allowed(%Console.AI.Nexus{}), do: allowed()
  def allowed(%{base_url: url}) do
    case Console.cloud?() && proxy_url?(url) do
      true -> check_cutoff()
      _ -> :ok
    end
  end
  def allowed(_), do: :ok

  defp check_cutoff() do
    case account() do
      %Account{cutoffAt: at} = account when is_binary(at) -> {:error, cutoff_error(account)}
      _ -> :ok
    end
  end

  # this sits on the hot path of every llm call and nexus auth, so a slow or crashed account poll must not take
  # those down with it: fail open rather than letting the GenServer.call exit propagate
  defp account() do
    Console.Features.account()
  catch
    :exit, _ -> nil
  end
end
