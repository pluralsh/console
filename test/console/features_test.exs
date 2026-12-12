defmodule Console.FeaturesTest do
  use Console.DataCase, async: false
  alias Console.Plural.Queries
  alias Console.Features
  use Mimic

  setup :set_mimic_global

  describe "available?/1" do
    @tag :capture_log
    test "it can fetch features and cache them locally" do
      body = Jason.encode!(%{
        query: Queries.account_query(),
        variables: %{}
      })

      account = %{id: "id", availableFeatures: %{vpn: true}}
      expect(Req, :post, fn _, opts ->
        assert opts[:body] == body
        {:ok, %{body: Jason.encode!(%{data: %{account: account}})}}
      end)

      {:ok, pid} = Features.start()

      send pid, :poll

      res = GenServer.call(pid, :fetch)

      assert res.vpn
    end

    @tag :capture_log
    test "it falls back to the core account query if the plural api rejects the full one" do
      full = Jason.encode!(%{query: Queries.account_query(), variables: %{}})
      core = Jason.encode!(%{query: Queries.account_core_query(), variables: %{}})

      account = %{id: "id", availableFeatures: %{cd: true}}
      expect(Req, :post, 2, fn _, opts ->
        case opts[:body] do
          ^full ->
            {:ok, %{body: Jason.encode!(%{errors: [%{message: "Cannot query field \"cutoffAt\" on type \"Account\"."}]})}}
          ^core ->
            {:ok, %{body: Jason.encode!(%{data: %{account: account}})}}
        end
      end)

      {:ok, pid} = Features.start()

      send pid, :poll

      res = GenServer.call(pid, :fetch)

      assert res.cd
    end
  end

  describe "#check_license?/0" do
    test "if a license key is provided, it will verify" do
      if System.get_env("CONSOLE_LICENSE") do
        key = System.get_env("CONSOLE_LICENSE")
        {features, account} = Features.check_license(key)

        assert features.cd
        assert account.subscription.plan.name == "Enterprise"
      end
    end
  end
end
