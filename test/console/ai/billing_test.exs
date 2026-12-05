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

  describe "#billable?/0" do
    test "cloud consoles routed through the plural ai proxy are billable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)

      assert Billing.billable?()
    end

    test "cloud consoles with their own ai provider are not billable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @byok end)

      refute Billing.billable?()
    end

    test "self-hosted consoles are not billable" do
      stub(Console, :cloud?, fn -> false end)
      stub(Settings, :cached, fn -> @proxied end)

      refute Billing.billable?()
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
  end

  describe "#record/2" do
    test "it uses the configured provider for console's own calls" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      expect(Buffer, :add, fn i, _, _ ->
        assert_in_delta i, 100, 0.001
        :ok
      end)

      :ok = Billing.record(%{input_tokens: 100, output_tokens: 0}, "gpt-5.6-terra")
    end
  end

  describe "#allowed/0" do
    test "it refuses ai usage when plural has cut off the account" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)

      {:error, msg} = Billing.allowed()
      assert msg =~ "trial ai usage"
    end

    test "it refuses ai usage for delinquent accounts" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn ->
        %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z", delinquentAt: "2026-11-16T00:00:00Z"}
      end)

      {:error, msg} = Billing.allowed()
      assert msg =~ "unpaid invoices"
      assert Billing.cutoff?()
    end

    test "it allows ai usage for accounts that are not cut off" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @proxied end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{} end)

      :ok = Billing.allowed()
    end

    test "cutoffs are ignored when not billable" do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn -> @byok end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)

      :ok = Billing.allowed()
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

    test "it retries a failed report with the same idempotency key" do
      pid = start_supervised!({Buffer, name: :billing_test_buffer})
      Buffer.add(pid, 1_000_000, 0, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{input: 1} -> {:error, "network error"} end)

      %{pending: %{id: id}} = Buffer.flush(pid)

      Buffer.add(pid, 3_000_000, 0, 0)
      expect(Console.Plural.Billing, :record_ai_usage, fn %{id: ^id, input: 1} -> {:ok, 1} end)

      state = Buffer.flush(pid)
      refute state.pending
      assert_in_delta state.input, 3_000_000, 0.001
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
