defmodule Console.AI.Billing do
  @moduledoc """
  Usage based billing for llm token spend on Plural Cloud.

  Tokens are only billable when this is a cloud console whose ai provider is still routed through Plural's ai proxy
  (openai, or anthropic once it's proxied too).  They're metered where they leave Plural: Console's own llm calls
  (`Console.AI.Provider.Base`) and every request served by nexus, which reports its usage over grpc since its api can
  be hit directly.  Agent runs and devboxes reach the proxy through nexus, so their self-reported usage isn't billed.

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

  @trial_error "your Plural account has used up its trial ai usage, enable billing to continue using ai"
  @delinquent_error "your Plural account has unpaid invoices, update your payment method to continue using ai"

  @doc """
  Why ai usage is refused for a cut off account
  """
  @spec cutoff_error(Account.t | nil) :: binary
  def cutoff_error(%Account{delinquentAt: at}) when is_binary(at), do: @delinquent_error
  def cutoff_error(_), do: @trial_error

  @doc """
  Whether llm usage on this console is billed through Plural
  """
  @spec billable?() :: boolean
  def billable?(), do: Console.cloud?() && proxied?(Settings.cached())

  @doc """
  Whether the ai settings still route llm requests through Plural's ai proxy
  """
  @spec proxied?(DeploymentSettings.t | nil) :: boolean
  def proxied?(%DeploymentSettings{ai: %{enabled: true, provider: :openai, openai: %{base_url: url}}}), do: proxy_url?(url)
  def proxied?(%DeploymentSettings{ai: %{enabled: true, provider: :anthropic, anthropic: %{base_url: url}}}), do: proxy_url?(url)
  def proxied?(_), do: false

  defp proxy_url?(url) when is_binary(url), do: String.starts_with?(url, Console.conf(:ai_proxy_url))
  defp proxy_url?(_), do: false

  @doc """
  Records the tokens of a single llm call made by Console itself, against the model of the configured provider
  """
  @spec record(map | nil, binary | nil) :: :ok
  def record(%{} = usage, model) do
    with true <- Console.cloud?(),
         %DeploymentSettings{ai: %{provider: provider}} <- Settings.cached() do
      record(usage, provider, model)
    else
      _ -> :ok
    end
  end
  def record(_, _), do: :ok

  @doc """
  Records token usage for a provider and model, eg as reported by nexus.  Usage is normalized into benchmark credits
  per line item (see `Console.AI.Billing.Pricing`) and buffered for the next flush to Plural.
  """
  @spec record(map | nil, atom | binary | nil, binary | nil) :: :ok
  def record(%{} = usage, provider, model) do
    with true <- billable?(),
         %{input: i, output: o, reasoning: r} when i > 0 or o > 0 or r > 0 <- Pricing.normalize(provider, model, usage) do
      Buffer.add(i, o, r)
    else
      _ -> :ok
    end
  end
  def record(_, _, _), do: :ok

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
    with true <- billable?(),
         %Account{cutoffAt: at} = account when is_binary(at) <- Console.Features.account() do
      {:error, cutoff_error(account)}
    else
      _ -> :ok
    end
  end
end
