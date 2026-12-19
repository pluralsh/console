defmodule Console.Deployments.PubSub.GovernanceTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.PubSub
  alias Console.Deployments.PubSub.Governance

  describe "PullRequestCreated" do
    test "it can handle a pull request created event" do
      governance = insert(:pr_governance, configuration: %{webhook: %{url: "https://webhook.url"}})
      pr = insert(:pull_request, governance: governance, status: :open)

      expect(Req, :post, fn "https://webhook.url/v1/open", _ ->
        state = Jason.encode!(%{service_now_id: "1234567890"})
        {:ok, %Req.Response{status: 200, body: state}}
      end)

      event = %PubSub.PullRequestCreated{item: pr}
      :ok = Governance.handle_event(event)

      assert refetch(pr).governance_state == %{"service_now_id" => "1234567890"}
    end
  end

  describe "PullRequestUpdated" do
    test "it will call the open callback if the governance has changed" do
      governance = insert(:pr_governance, configuration: %{webhook: %{url: "https://webhook.url"}})
      pr = insert(:pull_request, governance: governance, status: :open, governance_changed: true)

      expect(Req, :post, fn "https://webhook.url/v1/open", _ ->
        state = Jason.encode!(%{service_now_id: "1234567890"})
        {:ok, %Req.Response{status: 200, body: state}}
      end)

      event = %PubSub.PullRequestUpdated{item: pr}
      :ok = Governance.handle_event(event)

      assert refetch(pr).governance_state == %{"service_now_id" => "1234567890"}
    end

    test "it can handle a pull request updated event" do
      governance = insert(:pr_governance, configuration: %{webhook: %{url: "https://webhook.url"}})
      pr = insert(:pull_request, governance: governance, status: :merged)

      expect(Req, :post, fn "https://webhook.url/v1/close", _ ->
        state = Jason.encode!(%{service_now_id: "1234567890"})
        {:ok, %Req.Response{status: 200, body: state}}
      end)

      event = %PubSub.PullRequestUpdated{item: pr}
      :ok = Governance.handle_event(event)
    end
  end

  describe "PullRequestMergeCronSet" do
    test "it comments that plural is watching the pr on its merge cron" do
      insert(:scm_connection, default: true, type: :github, token: "token")
      pr = insert(:pull_request,
        url: "https://github.com/pluralsh/console/pull/1",
        status: :open,
        merge_cron: "*/5 * * * *",
        comment_id: "existing"
      )

      expect(Tentacat.Pulls.Reviews, :create, fn _, "pluralsh", "console", "1", %{"body" => body} ->
        assert body =~ "Plural is watching this pull request"
        assert body =~ "*/5 * * * *"
        assert body =~ "once it's approved"
        {200, %{"id" => 1}, nil}
      end)

      :ok = Governance.handle_event(%PubSub.PullRequestMergeCronSet{item: pr})
    end

    test "it ignores prs that are no longer open" do
      insert(:scm_connection, default: true, type: :github, token: "token")
      pr = insert(:pull_request, status: :merged, merge_cron: "*/5 * * * *")
      reject(Tentacat.Pulls.Reviews, :create, 5)

      :ok = Governance.handle_event(%PubSub.PullRequestMergeCronSet{item: pr})
    end
  end
end
