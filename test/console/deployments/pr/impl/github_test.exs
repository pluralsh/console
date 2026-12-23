defmodule Console.Deployments.Pr.Impl.GithubTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Console.Deployments.Pr.Impl.Github
  alias Console.Deployments.Pr.Review
  alias Console.Schema.{PullRequest, ScmConnection}

  test "fetches pull request title, body, and head commit" do
    connection = %ScmConnection{type: :github, token: "token"}

    expect(Tentacat.Pulls, :find, fn _, "pluralsh", "console", "42" ->
      {200,
       %{
         "title" => "Agent review support",
         "body" => "Adds normalized reviews.",
         "head" => %{"sha" => "head-sha"}
       }, nil}
    end)

    assert {:ok,
            %{
              title: "Agent review support",
              body: "Adds normalized reviews.",
              commit_sha: "head-sha"
            }} =
             Github.pr_details(connection, "https://github.com/pluralsh/console/pull/42")
  end

  test "starts a check run with a link to the agent run" do
    connection = %ScmConnection{type: :github, token: "token"}
    pr = %PullRequest{url: "https://github.com/pluralsh/console/pull/42"}

    expect(Tentacat, :post, fn "repos/pluralsh/console/check-runs", _, body ->
      assert body.status == :in_progress
      assert body.head_sha == "head-sha"
      assert body.details_url == "https://console.example.com/ai/agent-runs/run-id"
      assert body.output.summary == "[View agent run](https://console.example.com/ai/agent-runs/run-id)"
      {201, %{"id" => 123}, nil}
    end)

    assert {:ok, "123"} =
             Github.commit_status(connection, pr, nil, :running, %{
               sha: "head-sha",
               url: "https://console.example.com/ai/agent-runs/run-id",
               name: "Plural: Agent review",
               description: "Plural agent review",
               summary: "[View agent run](https://console.example.com/ai/agent-runs/run-id)"
             })
  end

  for {status, conclusion} <- [successful: :success, failed: :failure, cancelled: :cancelled] do
    test "completes a check run as #{status}" do
      status = unquote(status)
      conclusion = unquote(conclusion)
      connection = %ScmConnection{type: :github, token: "token"}
      pr = %PullRequest{url: "https://github.com/pluralsh/console/pull/42"}

      expect(Tentacat, :patch, fn "repos/pluralsh/console/check-runs/123", _, body ->
        assert body.status == :completed
        assert body.conclusion == conclusion
        assert body.completed_at
        {200, %{"id" => 123}, nil}
      end)

      assert {:ok, "123"} =
               Github.commit_status(connection, pr, "123", status, %{
                 sha: "head-sha",
                 url: "https://console.example.com/ai/agent-runs/run-id",
                 name: "Plural: Agent review",
                 description: "Plural agent review"
               })
    end
  end

  test "creates a summary issue comment and inline review comments" do
    connection = %ScmConnection{type: :github, token: "token"}
    pr = %PullRequest{url: "https://github.com/pluralsh/console/pull/42"}

    review =
      Review.new(%{
        url: pr.url,
        confidence: :b,
        summary: "Safe refactor",
        confidence_comment: "One issue should be addressed.",
        comments: [
          %{
            filename: "lib/example.ex",
            line: 12,
            title: "Unhandled error",
            body: "Handle this error.",
            priority: :p1
          },
          %{
            filename: "lib/other.ex",
            line: 20,
            title: "Uncovered branch",
            body: "Cover this branch.",
            priority: :p2
          }
        ]
      })

    expect(Tentacat, :post, fn "repos/pluralsh/console/issues/42/comments", _, body ->
      assert body.body =~ "### Plural Summary"
      assert body.body =~ "### Mergeability Grade: B"
      {201, %{"id" => 10}, nil}
    end)

    expect(Tentacat.Pulls.Reviews, :create, fn _, "pluralsh", "console", "42", body ->
      assert body == %{
               "event" => "COMMENT",
               "comments" => [
                 %{
                   body:
                     ~s(<img src="#{Console.url("/review-priority-p1.svg")}" alt="P1" width="26" height="20" align="absmiddle"> **Unhandled error**\n\nHandle this error.),
                   line: 12,
                   path: "lib/example.ex",
                   side: "RIGHT"
                 },
                 %{
                   body:
                     ~s(<img src="#{Console.url("/review-priority-p2.svg")}" alt="P2" width="26" height="20" align="absmiddle"> **Uncovered branch**\n\nCover this branch.),
                   line: 20,
                   path: "lib/other.ex",
                   side: "RIGHT"
                 }
               ]
             }
      {201, %{"id" => 11}, nil}
    end)

    assert {:ok, "10"} = Github.agent_review(connection, pr, review)
  end

  test "updates the existing summary issue comment" do
    connection = %ScmConnection{type: :github, token: "token"}

    pr = %PullRequest{
      url: "https://github.com/pluralsh/console/pull/42",
      comment_id: "10"
    }

    review =
      Review.new(%{
        url: pr.url,
        confidence: :a,
        summary: "Ready to merge",
        confidence_comment: "No issues found."
      })

    expect(Tentacat, :patch, fn "repos/pluralsh/console/issues/comments/10", _, body ->
      assert body.body =~ "Ready to merge"
      {200, %{"id" => 10}, nil}
    end)

    assert {:ok, "10"} = Github.agent_review(connection, pr, review)
  end

  describe "create/4" do
    setup do
      pr = %Console.Schema.PrAutomation{
        ignore_templates: true,
        title: "a title",
        message: "a body",
        branch: "main",
        identifier: "pluralsh/console",
        connection: %ScmConnection{type: :github, token: "token"}
      }
      {:ok, pr: pr}
    end

    test "it creates a pull request with extended http timeouts", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn client, "pluralsh", "console", %{head: "feature", base: "main"} ->
        assert client.request_options[:recv_timeout] == :timer.seconds(60)
        {201, %{"html_url" => "https://github.com/pluralsh/console/pull/1", "number" => 1}, nil}
      end)

      {:ok, %{url: "https://github.com/pluralsh/console/pull/1"}} = Github.create(pr, "feature", %{})
    end

    test "it retries transient connection errors", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn _, _, _, _ -> raise HTTPoison.Error, reason: :closed end)
      expect(Tentacat.Pulls, :create, fn _, _, _, _ ->
        {201, %{"html_url" => "https://github.com/pluralsh/console/pull/2", "number" => 2}, nil}
      end)

      {:ok, %{url: "https://github.com/pluralsh/console/pull/2"}} = Github.create(pr, "feature", %{})
    end

    test "a retry adopts the pull request a dropped connection already created", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn _, _, _, _ -> raise HTTPoison.Error, reason: :closed end)
      expect(Tentacat.Pulls, :create, fn _, _, _, _ ->
        {422, %{"message" => "Validation Failed", "errors" => [%{"message" => "A pull request already exists for pluralsh:feature."}]}, nil}
      end)
      expect(Tentacat.Pulls, :filter, fn _, "pluralsh", "console", %{head: "pluralsh:feature", base: "main", state: "open"} ->
        {200, [%{"html_url" => "https://github.com/pluralsh/console/pull/3", "number" => 3}], nil}
      end)

      {:ok, %{url: "https://github.com/pluralsh/console/pull/3"}} = Github.create(pr, "feature", %{})
    end

    test "it doesn't adopt existing pull requests on a first attempt", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn _, _, _, _ ->
        {422, %{"message" => "Validation Failed"}, nil}
      end)
      reject(Tentacat.Pulls, :filter, 4)

      {:error, "failed to create pull request: " <> _} = Github.create(pr, "feature", %{})
    end

    test "a caller retrying a create whose answer it lost adopts the open pull request on a first attempt", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn _, _, _, _ ->
        {422, %{"message" => "Validation Failed", "errors" => [%{"message" => "A pull request already exists for pluralsh:feature."}]}, nil}
      end)
      expect(Tentacat.Pulls, :filter, fn _, "pluralsh", "console", %{head: "pluralsh:feature", base: "main", state: "open"} ->
        {200, [%{"html_url" => "https://github.com/pluralsh/console/pull/3", "number" => 3}], nil}
      end)

      {:ok, %{url: "https://github.com/pluralsh/console/pull/3"}} = Github.create(%{pr | adopt_existing: true}, "feature", %{})
    end

    test "it gives up on persistent transient errors without raising", %{pr: pr} do
      expect(Tentacat.Pulls, :create, 3, fn _, _, _, _ -> raise HTTPoison.Error, reason: :timeout end)

      {:error, "failed to create pull request: :timeout"} = Github.create(pr, "feature", %{})
    end

    test "it doesn't retry non-transient errors", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn _, _, _, _ -> raise HTTPoison.Error, reason: :nxdomain end)

      {:error, "failed to create pull request: :nxdomain"} = Github.create(pr, "feature", %{})
    end

    test "an empty error body is reported with its status instead of null", %{pr: pr} do
      expect(Tentacat.Pulls, :create, fn _, _, _, _ -> {400, nil, nil} end)
      reject(Tentacat.Pulls, :filter, 4)

      {:error, msg} = Github.create(pr, "feature", %{})
      assert msg =~ "status 400"
      refute msg =~ "null"
    end

    test "it retries 5xx responses and adopts a pull request that was created anyway", %{pr: pr} do
      expect(Tentacat.Pulls, :create, 3, fn _, _, _, _ -> {502, nil, nil} end)
      expect(Tentacat.Pulls, :filter, fn _, "pluralsh", "console", _ ->
        {200, [%{"html_url" => "https://github.com/pluralsh/console/pull/4", "number" => 4}], nil}
      end)

      {:ok, %{url: "https://github.com/pluralsh/console/pull/4"}} = Github.create(pr, "feature", %{})
    end
  end
end
