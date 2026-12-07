defmodule ConsoleWeb.AIControllerBillingTest do
  use ConsoleWeb.ConnCase, async: false
  use Mimic
  alias Console.Devboxes.Credentials
  alias Console.Deployments.Settings
  alias Console.Schema.DeploymentSettings

  describe "plural cloud trial cutoffs" do
    test "it returns 402 when plural has cut off the account and the route proxies to plural", %{conn: conn} do
      stub(Console, :cloud?, fn -> true end)
      stub(Settings, :cached, fn ->
        %DeploymentSettings{ai: %DeploymentSettings.AI{
          enabled: true,
          provider: :openai,
          openai: %DeploymentSettings.OpenAI{base_url: "http://ai-proxy.ai-proxy:8000/openai/v1"}
        }}
      end)
      stub(Console.Features, :account, fn -> %Console.Plural.Account{cutoffAt: "2026-11-30T00:00:00Z"} end)
      inst = insert(:devbox_instance)
      {:ok, token, _} = Credentials.mint_ai_proxy_token(inst)

      body =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> post("/ext/v1/ai/openai/v1/chat/completions", %{})
        |> response(402)

      assert body =~ "trial ai usage"
    end
  end
end
