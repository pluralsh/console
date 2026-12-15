defmodule Console.AI.BillingTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.AI.Billing
  alias Console.AI.Billing.Buffer
  alias Console.Deployments.Settings
  alias Console.Schema.DeploymentSettings

  setup :set_mimic_global

  @proxied %DeploymentSettings{ai: %{
    enabled: true,
    provider: :openai,
    openai: %{base_url: "http://ai-proxy.ai-proxy:8000/openai/v1"}
  }}

  @byok %DeploymentSettings{ai: %{
    enabled: true,
    provider: :openai,
    openai: %{base_url: "https://api.openai.com/v1"}
  }}

  # proxied openai, with the customer's own anthropic and bedrock credentials alongside
  @mixed %DeploymentSettings{ai: %{
    enabled: true,
    provider: :openai,
    tool_provider: :anthropic,
    openai: %{base_url: "http://ai-proxy.ai-proxy:8000/openai/v1"},
    anthropic: %{base_url: "https://api.anthropic.com", access_token: "sk-ant"},
    bedrock: %{model_id: "anthropic.claude-sonnet-4-5-20250929-v1:0"}
  }}

  describe "#billable?/1" do
    test "cloud consoles routed through the plural ai proxy are billable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)

      assert Billing.billable?("openai")
    end

    test "cloud consoles with their own ai provider are not billable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @byok end)

      refute Billing.billable?("openai")
    end

    test "self-hosted consoles are not billable" do
      stub(Console, :cloud?, fn -> false end)
      stub(Settings, :cached, fn -> @proxied end)

      refute Billing.billable?("openai")
    end
  end

  describe "#record/3" do
    test "it buffers model-normalized usage when billable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      expect(Buffer, :add, fn i, o, r ->
        assert_in_delta i, 1_000_000, 0.001
        assert_in_delta o, 500_000, 0.001
        assert_in_delta r, 0, 0.001
        :ok
      end)

      :ok = Billing.record(%{input_tokens: 1_000_000, output_tokens: 500_000}, "openai", "gpt-5.6-terra")
    end

    test "it ignores usage when not billable" do
      stub(Console, :cloud?, fn -> false end)
      reject(Buffer, :add, 3)

      :ok = Billing.record(%{input_tokens: 150, output_tokens: 60}, "openai", "gpt-5.6-terra")
    end

    test "it ignores usage from a provider using the customer's own credentials" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @mixed end)
      reject(Buffer, :add, 3)

      :ok = Billing.record(%{input_tokens: 150, output_tokens: 60}, "anthropic", "claude-sonnet-5-5")
      :ok = Billing.record(%{input_tokens: 150, output_tokens: 60}, "bedrock", "anthropic.claude-sonnet-4-5-20250929-v1:0")
    end

    test "it bills a proxied provider even when it isn't the default" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> %{@mixed | ai: %{@mixed.ai | provider: :anthropic}} end)
      expect(Buffer, :add, fn _, _, _ -> :ok end)

      :ok = Billing.record(%{input_tokens: 150, output_tokens: 60}, "openai", "gpt-5.6-terra")
    end
  end

  describe "#record_request/4" do
    test "it bills console's own calls sent to the plural ai proxy" do
      stub(Console, :cloud?, fn -> true end)
      expect(Buffer, :add, fn i, _, _ ->
        assert_in_delta i, 100, 0.001
        :ok
      end)

      :ok = Billing.record_request(%{input_tokens: 100, output_tokens: 0}, :openai, "gpt-5.6-terra", "http://ai-proxy.ai-proxy:8000/openai/v1")
    end

    test "it ignores console's own calls sent with the customer's own credentials" do
      stub(Console, :cloud?, fn -> true end)
      reject(Buffer, :add, 3)

      :ok = Billing.record_request(%{input_tokens: 100, output_tokens: 10}, :anthropic, "claude-sonnet-5-5", "https://api.anthropic.com")
      :ok = Billing.record_request(%{input_tokens: 100, output_tokens: 10}, :anthropic, "claude-sonnet-5-5", nil)
    end

    test "it ignores self-hosted consoles" do
      stub(Console, :cloud?, fn -> false end)
      reject(Buffer, :add, 3)

      :ok = Billing.record_request(%{input_tokens: 100, output_tokens: 10}, :openai, "gpt-5.6-terra", "http://ai-proxy.ai-proxy:8000/openai/v1")
    end
  end

  describe "embedding usage" do
    test "embeddings sent to the plural ai proxy are billed by their input tokens" do
      stub(Console, :cloud?, fn -> true end)
      expect(ReqLLM, :embed, fn _, ["some text"], opts ->
        assert opts[:return_usage]
        {:ok, %{embedding: [[0.1, 0.2]], usage: %{input_tokens: 1_000, output_tokens: 0}}}
      end)
      expect(Billing, :record_request, fn %{input_tokens: 1_000, output_tokens: 0}, :openai, _, "http://ai-proxy.ai-proxy:8000/openai/v1" -> :ok end)

      {:ok, [{"some text", [0.1, 0.2]}]} =
        Console.AI.OpenAI.embeddings(Console.AI.OpenAI.new(%{base_url: "http://ai-proxy.ai-proxy:8000/openai/v1"}), "some text")
    end

    test "embeddings using the customer's own credentials are not billed" do
      stub(Console, :cloud?, fn -> true end)
      expect(ReqLLM, :embed, fn _, _, _ -> {:ok, %{embedding: [[0.1]], usage: %{input_tokens: 1_000}}} end)
      reject(Buffer, :add, 3)

      {:ok, [_]} = Console.AI.OpenAI.embeddings(Console.AI.OpenAI.new(%{access_token: "sk"}), "some text")
    end
  end

  describe "#record_report/2" do
    test "it ignores a report id it has already recorded" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      expect(Buffer, :add, 1, fn _, _, _ -> :ok end)

      id = Ecto.UUID.generate()
      usages = [{%{input_tokens: 100, output_tokens: 10}, "openai", "gpt-5.6-terra"}]
      :ok = Billing.record_report(id, usages)
      :ok = Billing.record_report(id, usages)
    end

    test "reports without an id are always recorded" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      expect(Buffer, :add, 2, fn _, _, _ -> :ok end)

      usages = [{%{input_tokens: 100, output_tokens: 10}, "openai", "gpt-5.6-terra"}]
      :ok = Billing.record_report("", usages)
      :ok = Billing.record_report("", usages)
    end
  end

  describe "#cutoff/0" do
    test "it lists the proxied providers when plural has cut off the account" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @mixed end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)

      # only proxied openai, not the customer's own anthropic or bedrock
      {:error, msg, ["openai"]} = Billing.cutoff()
      assert msg =~ "trial ai usage"
    end

    test "it explains delinquent cutoffs" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn ->
        %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z", delinquentAt: "2026-11-16T00:00:00Z"}
      end)

      {:error, msg, _} = Billing.cutoff()
      assert msg =~ "unpaid invoices"
    end

    test "it allows ai usage for accounts that are not cut off" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{} end)

      :ok = Billing.cutoff()
    end

    test "it fails open if the account poll is unavailable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn -> exit(:timeout) end)

      :ok = Billing.cutoff()
    end

    test "cutoffs are ignored when no provider is proxied" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @byok end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)

      :ok = Billing.cutoff()
    end

    test "cutoffs are ignored on self-hosted consoles" do
      stub(Console, :cloud?, fn -> false end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)

      :ok = Billing.cutoff()
    end
  end

  describe "#allowed/1" do
    setup do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @mixed end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)
      :ok
    end

    test "it refuses clients sent to the plural ai proxy when cut off" do
      {:error, _} = Billing.allowed(%Console.AI.OpenAI{base_url: "http://ai-proxy.ai-proxy:8000/openai/v1"})
    end

    test "it leaves nexus to enforce the cutoff per provider" do
      :ok = Billing.allowed(%Console.AI.Nexus{url: "http://nexus:8080"})
    end

    test "it allows clients using the customer's own credentials when cut off" do
      :ok = Billing.allowed(%Console.AI.Anthropic{base_url: "https://api.anthropic.com"})
      :ok = Billing.allowed(%Console.AI.OpenAI{access_key: "sk"})
    end
  end

  describe "Buffer" do
    setup do
      # the buffer flushes on shutdown too, so never let it reach the real plural api
      stub(Console.Plural.Billing, :record_ai_usage, fn _ -> {:ok, 0} end)
      :ok
    end

    test "it flushes whole units of 1m tokens per line item and keeps the remainder" do
      pid = start_supervised!({Buffer, name: :billing_test_buffer})
      Buffer.add(pid, 2_500_000, 400_000, 1_200_000.5)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{id: id, input: 2, output: 0, reasoning: 1} when is_binary(id) -> {:ok, 2} end)

      state = Buffer.flush(pid)

      assert_in_delta state.input, 500_000, 0.001
      assert_in_delta state.output, 400_000, 0.001
      assert_in_delta state.reasoning, 200_000.5, 0.001
      refute state.pending

      Buffer.add(pid, 600_000, 600_000, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{input: 1, output: 1, reasoning: 0} -> {:ok, 2} end)

      state = Buffer.flush(pid)
      assert_in_delta state.input, 100_000, 0.001
      assert_in_delta state.output, 0, 0.001
    end

    @tag :capture_log
    test "it retries a failed report with the same idempotency key" do
      pid = start_supervised!({Buffer, name: :billing_test_buffer})
      Buffer.add(pid, 1_000_000, 0, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{input: 1} -> {:error, "network error"} end)

      %{pending: %{id: id}} = Buffer.flush(pid)

      Buffer.add(pid, 3_000_000, 0, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{id: ^id, input: 1} -> {:ok, 1} end)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{id: new_id, input: 3} when new_id != id -> {:ok, 3} end)

      # the retry goes out as-is, then the units buffered since are reported under a new key
      state = Buffer.flush(pid)
      refute state.pending
      assert_in_delta state.input, 0, 0.001
    end

    @tag :capture_log
    test "it flushes units buffered after a failed report once the retry succeeds" do
      pid = start_supervised!({Buffer, name: :billing_test_buffer})
      Buffer.add(pid, 1_000_000, 0, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{input: 1} -> {:error, "network error"} end)

      %{pending: %{id: id}} = Buffer.flush(pid)

      Buffer.add(pid, 3_000_000, 0, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{id: ^id, input: 1} -> {:ok, 1} end)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{id: new_id, input: 3} when new_id != id -> {:ok, 3} end)

      # terminate flushes once, which must also report the 3 units buffered since the failure
      :ok = stop_supervised(Buffer)
      verify!()
    end

    test "it does nothing with less than a unit buffered" do
      pid = start_supervised!({Buffer, name: :billing_test_buffer})
      Buffer.add(pid, 999_999, 999_999, 999_999)
      reject(Console.Plural.Billing, :record_ai_usage, 1)

      state = Buffer.flush(pid)
      assert_in_delta state.input, 999_999, 0.001
    end
  end
end
