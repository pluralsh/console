defmodule Console.Deployments.Pr.TargetTest do
  use ExUnit.Case, async: true
  use Mimic
  alias Console.Deployments.Pr.{Dispatcher, Target}
  alias Console.Schema.ScmConnection

  @head "feature/fix"
  @base "stable"

  test "uses provider repository identity and rejects cross-repository PRs" do
    for {type, repo, path, source, payload} <- [
      {:github, "https://github.com/acme/app", "/pull/1", ["head", "repo", "id"], %{
        "html_url" => "https://github.com/acme/app/pull/1",
        "head" => %{"ref" => @head, "repo" => %{"id" => 1}}, "base" => %{"ref" => @base, "repo" => %{"id" => 1}}
      }},
      {:gitlab, "https://gitlab.com/group/sub/app", "/-/merge_requests/1", ["source_project_id"], %{
        "web_url" => "https://gitlab.com/group/sub/app/-/merge_requests/1", "source_branch" => @head,
        "target_branch" => @base, "source_project_id" => 1, "target_project_id" => 1
      }},
      {:bitbucket, "https://bitbucket.org/acme/app", "/pull-requests/1", ["source", "repository", "uuid"], %{
        "links" => %{"html" => %{"href" => "https://bitbucket.org/acme/app/pull-requests/1"}},
        "source" => %{"branch" => %{"name" => @head}, "repository" => %{"uuid" => "repo"}},
        "destination" => %{"branch" => %{"name" => @base}, "repository" => %{"uuid" => "repo"}}
      }},
      {:azure_devops, "https://dev.azure.com/org/proj/_git/app", "/pullrequest/1", ["forkSource"], %{
        "sourceRefName" => "refs/heads/#{@head}", "targetRefName" => "refs/heads/#{@base}",
        "repository" => %{"webUrl" => "https://dev.azure.com/org/proj/_git/app"}, "pullRequestId" => 1
      }}
    ] do
      url = repo <> path
      conn = %ScmConnection{type: type}
      expect(Dispatcher, :pr_details, fn ^conn, ^url -> {:ok, %{target: Target.from_pr(type, payload)}} end)
      assert {:ok, %{head_branch: @head, branch: @base}} = Target.resolve(conn, repo, url, nil, nil)
      assert is_nil(Target.from_pr(type, put_in(payload, source, 2)))
    end
  end

  test "data center uses the configured origin and PR repository metadata" do
    conn = %ScmConnection{type: :bitbucket_datacenter, base_url: "https://git.example:8443/scm"}
    repo = "https://git.example:8443/scm/proj/app.git"
    url = "https://git.example:8443/projects/PROJ/repos/app/pull-requests/12"
    pr = %{"id" => 12, "fromRef" => %{"id" => "refs/heads/#{@head}", "repository" => %{"id" => 1}},
      "toRef" => %{"id" => "refs/heads/#{@base}", "repository" => %{"id" => 1, "project" => %{"key" => "PROJ"}, "slug" => "app"}}}
    expect(Dispatcher, :pr_details, fn ^conn, ^url -> {:ok, %{target: Target.from_datacenter(conn, pr)}} end)
    assert {:ok, %{head_branch: @head, branch: @base}} = Target.resolve(conn, repo, url, @head, nil)
    assert is_nil(Target.from_datacenter(conn, put_in(pr, ["fromRef", "repository", "id"], 2)))
    assert {:error, _} = Target.validate_repository(conn, repo, String.replace(url, ":8443", ":9443"))
  end

  test "rejects a repository or PR URL on an origin outside the SCM connection" do
    conn = %ScmConnection{type: :github}
    reject(Dispatcher, :pr_details, 2)
    for origin <- ["https://other.example", "https://github.com:8443"] do
      assert {:error, _} = Target.resolve(conn, "#{origin}/a/b.git", "#{origin}/a/b/pull/1", nil, nil)
    end
    assert {:error, _} = Target.resolve(conn, "https://github.com/a/b", "https://github.com/a/c/pull/1", nil, nil)
  end

  test "rejects a head, repository or PR number that does not match the SCM response" do
    conn = %ScmConnection{type: :github}
    repo = "https://github.com/acme/app"
    url = repo <> "/pull/1"
    for {canonical, head} <- [{url, "other-branch"}, {repo <> "/pull/2", nil}, {"https://github.com/other/app/pull/1", nil}] do
      expect(Dispatcher, :pr_details, fn ^conn, ^url -> {:ok, %{target: %{head: @head, base: @base, url: canonical}}} end)
      assert {:error, _} = Target.resolve(conn, repo, url, head, nil)
    end
  end
end
