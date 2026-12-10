defmodule Console.Deployments.Pr.Target do
  @moduledoc """
  Resolves the repository and branches of an existing pull request before a coding
  agent can write to it. Source and destination repository identities come from SCM.
  """
  alias Console.Deployments.Pr.{Dispatcher, Git}
  alias Console.Schema.ScmConnection

  def resolve(conn, repository, url, head, base) do
    with {:ok, %{number: number}} <- repository_pr(conn, repository, url),
         {:ok, %{target: %{url: canonical, head: h, base: b}}} when is_binary(h) and h != "" and is_binary(b) and b != "" and h != b <-
           Dispatcher.pr_details(conn, url),
         {:ok, %{number: ^number}} <- repository_pr(conn, repository, canonical),
         true <- head in [nil, h] and base in [nil, b] do
      {:ok, %{head_branch: h, branch: b}}
    else
      _ -> {:error, "the assigned pull request must have matching branches in the agent run repository"}
    end
  end

  def validate_repository(conn, repository, url) do
    with {:ok, _} <- repository_pr(conn, repository, url), do: :ok
  end

  defp repository_pr(%ScmConnection{} = conn, repository, url) when is_binary(repository) and is_binary(url) do
    with {:ok, %URI{scheme: "https", host: host, userinfo: nil, path: path} = uri} when is_binary(host) and is_binary(path) <- URI.new(url),
         authority when is_binary(authority) <- Git.https_authority(uri),
         ^authority <- Git.scm_authority(conn),
         [prefix, ""] <- Regex.split(~r{/(?:pull|pull-requests|-/merge_requests|pullrequest)/[1-9]\d*/?$}i, path),
         true <- matches_repository?(conn.type, authority, prefix, Git.repository_key(repository)) do
      Dispatcher.pr_info(conn, url)
    else
      _ -> {:error, "the assigned pull request must belong to the agent run repository"}
    end
  end
  defp repository_pr(_, _, _), do: {:error, "the assigned pull request requires a valid SCM connection and repository"}

  defp matches_repository?(:bitbucket_datacenter, authority, prefix, repository) do
    case String.split(prefix, "/", trim: true) do
      ["projects", project, "repos", repo] ->
        # Bitbucket Data Center commonly lowercases the project key in HTTP clone URLs.
        Enum.any?([project, String.downcase(project)], fn key ->
          repository in ["#{authority}/scm/#{key}/#{repo}", "#{authority}/#{key}/#{repo}"]
        end)
      _ -> repository == authority <> prefix
    end
  end
  defp matches_repository?(_, authority, prefix, repository), do: repository == authority <> prefix

  def from_pr(:github, %{
    "html_url" => url, "head" => %{"ref" => h, "repo" => %{"id" => id}},
    "base" => %{"ref" => b, "repo" => %{"id" => id}}
  }) when is_integer(id), do: %{url: url, head: h, base: b}
  def from_pr(:gitlab, %{
    "web_url" => url, "source_project_id" => id, "target_project_id" => id, "source_branch" => h, "target_branch" => b
  }) when is_integer(id), do: %{url: url, head: h, base: b}
  def from_pr(:bitbucket, %{
    "links" => %{"html" => %{"href" => url}},
    "source" => %{"branch" => %{"name" => h}, "repository" => %{"uuid" => id}},
    "destination" => %{"branch" => %{"name" => b}, "repository" => %{"uuid" => id}}
  }) when is_binary(id) and id != "", do: %{url: url, head: h, base: b}
  def from_pr(:azure_devops, %{"forkSource" => source}) when not is_nil(source), do: nil
  def from_pr(:azure_devops, %{
    "repository" => %{"webUrl" => repo}, "pullRequestId" => id,
    "sourceRefName" => "refs/heads/" <> h, "targetRefName" => "refs/heads/" <> b
  }) when is_binary(repo) and is_integer(id), do: %{url: "#{repo}/pullrequest/#{id}", head: h, base: b}
  def from_pr(:azure_devops, %{
    "repository" => %{"remoteUrl" => clone}, "pullRequestId" => id,
    "sourceRefName" => "refs/heads/" <> h, "targetRefName" => "refs/heads/" <> b
  }) when is_binary(clone) and is_integer(id) do
    with {:ok, %URI{scheme: "https"} = uri} <- URI.new(clone) do
      %{url: "#{URI.to_string(%{uri | userinfo: nil})}/pullrequest/#{id}", head: h, base: b}
    else
      _ -> nil
    end
  end
  def from_pr(:azure_devops, %{
    "_links" => %{"html" => %{"href" => url}}, "sourceRefName" => "refs/heads/" <> h, "targetRefName" => "refs/heads/" <> b
  }), do: %{url: url, head: h, base: b}
  def from_pr(_, _), do: nil

  def from_datacenter(%ScmConnection{} = conn, %{
    "id" => number,
    "fromRef" => %{"id" => "refs/heads/" <> head, "repository" => %{"id" => id}},
    "toRef" => %{"id" => "refs/heads/" <> base, "repository" => %{"id" => id, "slug" => repo, "project" => %{"key" => project}}}
  }) when is_integer(id) and is_integer(number) and is_binary(project) and is_binary(repo) do
    %{url: "https://#{Git.scm_authority(conn)}/projects/#{project}/repos/#{repo}/pull-requests/#{number}", head: head, base: base}
  end
  def from_datacenter(_, _), do: nil
end
