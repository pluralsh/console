defmodule Console.Deployments.Pr.Impl.AzureTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Console.Deployments.Pr.Impl.Azure
  alias Console.Deployments.Pr.Review
  alias Console.Schema.{PullRequest, ScmConnection}

  test "creates inline threads with documented iteration context" do
    connection = %ScmConnection{
      type: :azure_devops,
      token: "token",
      azure: %ScmConnection.Azure{
        username: "user",
        organization: "org",
        project: "project"
      }
    }

    url = "https://dev.azure.com/org/project/_git/repo/pullrequest/42"
    pr = %PullRequest{url: url}

    review =
      Review.new(%{
        url: url,
        confidence: :b,
        summary: "Safe refactor",
        confidence_comment: "One finding needs attention.",
        comments: [
          %{
            filename: "lib/example.ex",
            line: 12,
            title: "Unhandled error",
            body: "Handle this error.",
            priority: :p1
          }
        ]
      })

    expect(Req, :get, 4, fn url, _opts ->
      cond do
        String.contains?(url, "/git/repositories/repo?") ->
          response(%{"id" => "repo-id"})

        String.contains?(url, "/iterations/2/changes?$top=2000&api-version=") ->
          response(%{
            "changeEntries" => [
              %{
                "changeTrackingId" => 7,
                "item" => %{"path" => "/lib/example.ex"}
              }
            ]
          })

        String.contains?(url, "/iterations?") ->
          response(%{"value" => [%{"id" => 1}, %{"id" => 2}]})
      end
    end)

    expect(Req, :post, 2, fn _, opts ->
      body = Jason.decode!(opts[:body])

      case body["pullRequestThreadContext"] do
        nil ->
          response(%{"id" => 10, "comments" => [%{"id" => 1}]})

        context ->
          assert context == %{
                   "changeTrackingId" => 7,
                   "iterationContext" => %{
                     "firstComparingIteration" => 1,
                     "secondComparingIteration" => 2
                   }
                 }

          response(%{"id" => 11})
      end
    end)

    assert {:ok, "10:1"} = Azure.agent_review(connection, pr, review)
  end

  describe "#merge/2" do
    setup do
      {:ok, connection: azure_connection(), pr: %PullRequest{url: "https://dev.azure.com/org/project/_git/repo/pullrequest/42"}}
    end

    test "it completes an active pr against its last merge source commit", %{connection: conn, pr: pr} do
      expect(Req, :get, 2, fn url, _ ->
        cond do
          String.contains?(url, "/git/repositories/repo?") -> response(%{"id" => "repo-id"})
          String.contains?(url, "/pullrequests/42?") -> response(azure_pr())
        end
      end)

      expect(Req, :patch, fn url, opts ->
        assert String.contains?(url, "/git/repositories/repo-id/pullrequests/42?")
        body = Jason.decode!(opts[:body])
        assert body["status"] == "completed"
        assert body["lastMergeSourceCommit"] == %{"commitId" => "abc123"}
        assert body["completionOptions"]["mergeStrategy"] == "squash"
        response(%{"status" => "completed"})
      end)

      assert :ok = Azure.merge(conn, pr)
    end

    test "it does not try to complete a pr with conflicts", %{connection: conn, pr: pr} do
      expect(Req, :get, 2, fn url, _ ->
        cond do
          String.contains?(url, "/git/repositories/repo?") -> response(%{"id" => "repo-id"})
          true -> response(azure_pr(%{"mergeStatus" => "conflicts"}))
        end
      end)
      reject(Req, :patch, 2)

      assert {:error, msg} = Azure.merge(conn, pr)
      assert msg =~ "conflicts"
    end

    test "it treats an already completed pr as merged", %{connection: conn, pr: pr} do
      expect(Req, :get, 2, fn url, _ ->
        cond do
          String.contains?(url, "/git/repositories/repo?") -> response(%{"id" => "repo-id"})
          true -> response(azure_pr(%{"status" => "completed"}))
        end
      end)
      reject(Req, :patch, 2)

      assert :ok = Azure.merge(conn, pr)
    end
  end

  describe "#mergeability/1" do
    test "it blocks drafts, rejections and policy failures" do
      assert {:error, _} = Azure.mergeability(azure_pr(%{"isDraft" => true}))
      assert {:error, _} = Azure.mergeability(azure_pr(%{"status" => "abandoned"}))
      assert {:error, _} = Azure.mergeability(azure_pr(%{"mergeStatus" => "rejectedByPolicy"}))
      assert {:error, msg} = Azure.mergeability(azure_pr(%{"reviewers" => [
        %{"displayName" => "a", "vote" => 10},
        %{"displayName" => "b", "vote" => -10}
      ]}))
      assert msg =~ "rejected"
      assert {:error, _} = Azure.mergeability(Map.delete(azure_pr(), "lastMergeSourceCommit"))
    end

    test "it allows an approved pr whose merge is still being computed" do
      assert {:ok, "abc123"} = Azure.mergeability(azure_pr(%{"mergeStatus" => "queued"}))
    end
  end

  describe "#pr/1" do
    test "it only marks prs approved when no reviewer is blocking" do
      event = fn reviewers ->
        %{"eventType" => "git.pullrequest.updated", "resource" => azure_pr(%{
          "reviewers" => reviewers,
          "repository" => %{"webUrl" => "https://dev.azure.com/org/project/_git/repo"},
          "pullRequestId" => 42
        })}
      end

      {:ok, _, attrs} = Azure.pr(event.([%{"displayName" => "a", "vote" => 5}]))
      assert attrs.approved
      assert attrs.approver == "a"

      {:ok, _, attrs} = Azure.pr(event.([%{"displayName" => "a", "vote" => 10}, %{"displayName" => "b", "vote" => -5}]))
      refute attrs[:approved]
    end
  end

  defp azure_connection do
    %ScmConnection{
      type: :azure_devops,
      token: "token",
      azure: %ScmConnection.Azure{username: "user", organization: "org", project: "project"}
    }
  end

  defp azure_pr(attrs \\ %{}) do
    Map.merge(%{
      "status" => "active",
      "isDraft" => false,
      "mergeStatus" => "succeeded",
      "sourceRefName" => "refs/heads/feature",
      "targetRefName" => "refs/heads/main",
      "title" => "title",
      "description" => "",
      "lastMergeSourceCommit" => %{"commitId" => "abc123"},
      "reviewers" => [%{"displayName" => "a", "vote" => 10}]
    }, attrs)
  end

  defp response(body) do
    {:ok, %Req.Response{status: 200, body: Jason.encode!(body)}}
  end
end
