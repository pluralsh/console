defmodule Console.Deployments.Pr.Impl.Github do
  import Console.Deployments.Pr.Utils
  alias Console.Deployments.Pr.{File, Review}
  alias Console.Schema.{PrAutomation, PullRequest, ScmWebhook, ScmConnection}
  alias Console.Jwt.Github
  require Logger

  @behaviour Console.Deployments.Pr.Dispatcher

  # httpoison's 5s receive timeout is too tight for creating pull requests on large repos
  @http_options [recv_timeout: :timer.seconds(60), timeout: :timer.seconds(15)]
  @transient_errors ~w(closed timeout connect_timeout econnreset)a
  @create_attempts 3
  @retry_backoff 250

  def create(pr, branch, ctx, labels \\ []) do
    with {:ok, client} <- client(pr),
         {:ok, owner, repo} <- identifier(pr),
         {:ok, title, body} <- description(pr, ctx),
         {:ok, %{"html_url" => url} = result} <- create_pull(client, owner, repo, Map.merge(%{
            head: branch,
            title: title,
            body: body,
            base: pr.branch || "main",
          }, if(pr.draft, do: %{draft: true}, else: %{})), !!pr.adopt_existing) do
      maybe_add_labels(client, owner, repo, result["number"], labels)
      {:ok, %{title: title, url: url, body: body, ref: branch, base: pr.branch || "main", owner: owner(result)}}
    end
  end

  # tentacat raises on transport errors, and a dropped connection or timeout can still have created the pull request.
  # So transient failures are retried, and a retry github rejects as a duplicate adopts the open pull request for
  # the branch, which the earlier attempt most likely created.  `adopt` does the same on a first attempt, for callers
  # retrying a create whose answer they lost.
  defp create_pull(client, owner, repo, attrs, adopt, attempt \\ 1) do
    case safe_request(fn -> Tentacat.Pulls.create(client, owner, repo, attrs) end) do
      {_, %{"html_url" => _} = result, _} -> {:ok, result}
      {422, body, _} when attempt > 1 or adopt -> existing_pull(client, owner, repo, attrs, 422, body)
      {status, _, _} when is_integer(status) and status >= 500 and attempt < @create_attempts ->
        retry_create(client, owner, repo, attrs, adopt, attempt)
      {:error, %HTTPoison.Error{reason: reason}} when reason in @transient_errors and attempt < @create_attempts ->
        retry_create(client, owner, repo, attrs, adopt, attempt)
      {:error, %HTTPoison.Error{reason: reason}} -> {:error, "failed to create pull request: #{inspect(reason)}"}
      {status, body, _} -> existing_or_error(client, owner, repo, attrs, status, body)
    end
  end

  defp retry_create(client, owner, repo, attrs, adopt, attempt) do
    :timer.sleep(@retry_backoff * attempt)
    create_pull(client, owner, repo, attrs, adopt, attempt + 1)
  end

  # an empty or 5xx response can still have created the pull request, so look for one before giving up
  defp existing_or_error(client, owner, repo, attrs, status, body) when is_integer(status) and status >= 500,
    do: existing_pull(client, owner, repo, attrs, status, body)
  defp existing_or_error(_, _, _, _, status, body), do: {:error, create_error(status, body)}

  defp existing_pull(client, owner, repo, %{head: head, base: base}, status, create_error) do
    case safe_request(fn -> Tentacat.Pulls.filter(client, owner, repo, %{head: "#{owner}:#{head}", base: base, state: "open"}) end) do
      {200, [%{"html_url" => _} = result | _], _} -> {:ok, result}
      _ -> {:error, create_error(status, create_error)}
    end
  end

  # github can answer with an empty body (nil), which would otherwise render as a bare "null"
  defp create_error(status, body) when body in [nil, "", %{}, []], do: "failed to create pull request: github responded with status #{inspect(status)} and no body"
  defp create_error(status, body), do: "failed to create pull request: [#{inspect(status)}] #{Jason.encode!(body)}"

  defp safe_request(fun) do
    fun.()
  rescue
    e in HTTPoison.Error -> {:error, e}
  end

  def webhook(%ScmConnection{} = conn, %ScmWebhook{owner: owner, hmac: hmac} = hook) do
    with {:ok, client} <- client(conn) do
      Tentacat.Organizations.Hooks.create(client, owner, %{
        "name" => "web",
        "active" => true,
        "events" => ["*"],
        "config" => %{
          "url" => ScmWebhook.url(hook),
          "content_type" => "json",
          "secret" => hmac,
        },
      })
      |> case do
        {_, %{"id" => _}, _} -> :ok
        {_, body, _} -> {:error, "failed to create webhook: #{Jason.encode!(body)}"}
      end
    end
  end

  def pr(%{"pull_request" => %{"html_url" => url} = pr} = event) do
    attrs = Map.merge(%{
      status: state(pr),
      ref: pr["head"]["ref"],
      base: get_in(pr, ["base", "ref"]),
      title: pr["title"],
      body: pr["body"],
      commit_sha: pr["head"]["sha"]
    }, pr_associations(pr_content(pr)))
    |> add_approver(event)
    |> Console.drop_nils()

    {:ok, url, attrs}
  end
  def pr(_), do: :ignore

  def merge(conn, %PullRequest{} = pr) do
    with {:ok, client} <- client(conn),
         {:ok, owner, repo, number} <- get_pull_id(pr.url) do
      case Tentacat.Pulls.merge(client, owner, repo, number, %{merge_method: "squash"}) do
        {_, %{"merged" => true}, _} -> :ok
        {_, body, _} -> {:error, "failed to merge pull request: #{Jason.encode!(body)}"}
      end
    end
  end

  defp add_approver(attrs, %{"review" => %{"state" => "approved", "user" => u}}),
    do: Map.put(attrs, :approver, u["email"] || u["login"])
  defp add_approver(attrs, _), do: attrs

  def review(conn, %PullRequest{url: url} = pr, body) do
    with {:ok, owner, repo, number} <- get_pull_id(url),
         {:ok, client} <- client(conn),
         body = %{"body" => filter_ansi(body), "event" => "COMMENT"} do

      case pr do
        %PullRequest{comment_id: id} when is_binary(id) ->
          Tentacat.put("repos/#{owner}/#{repo}/pulls/#{number}/reviews/#{id}", client, Map.delete(body, "event"))
        _ -> Tentacat.Pulls.Reviews.create(client, owner, repo, number, body)
      end
      |> case do
        {_, %{"id" => id}, _} -> {:ok, "#{id}"}
        {_, body, _} -> {:error, "failed to create review comment: #{Jason.encode!(body)}"}
      end
    end
  end

  def agent_review(conn, %PullRequest{url: url} = pr, %Review{} = review) do
    with {:ok, owner, repo, number} <- get_pull_id(url),
         {:ok, client} <- client(conn),
         {:ok, id} <- upsert_summary(client, owner, repo, number, pr.comment_id, review),
         :ok <- add_inline_comments(client, owner, repo, number, review.comments) do
      {:ok, id}
    end
  end

  def approve(conn, %PullRequest{url: url}, body) do
    with {:ok, owner, repo, number} <- get_pull_id(url),
         {:ok, client} <- client(conn),
         body = %{"body" => filter_ansi(body), "event" => "APPROVE"} do
      case Tentacat.Pulls.Reviews.create(client, owner, repo, number, body) do
        {_, %{"id" => id}, _} -> {:ok, "#{id}"}
        {_, body, _} -> {:error, "failed to create review comment: #{Jason.encode!(body)}"}
      end
    end
  end

  def files(conn, url) do
    with {:ok, owner, repo, number} <- get_pull_id(url),
         {:ok, client} <- client(conn),
         {_, %{} = pr, _} <- Tentacat.Pulls.find(client, owner, repo, number),
         {_, [_ | _] = files, _} <- Tentacat.Pulls.Files.list(client, owner, repo, number) do
      {:ok, to_files(client, url, pr, files)}
    else
      err ->
        Logger.info("failed to list pr files #{inspect(err)}")
        err
    end
  end

  def pr_info(url) do
    with {:ok, owner, repo, number} <- get_pull_id(url) do
      {:ok, %{owner: owner, repo: repo, number: number}}
    end
  end

  def pr_details(conn, url) do
    with {:ok, owner, repo, number} <- get_pull_id(url),
         {:ok, client} <- client(conn),
         {_, %{"title" => title} = pr, _} <- Tentacat.Pulls.find(client, owner, repo, number) do
      {:ok, %{title: title, target: Console.Deployments.Pr.Target.from_pr(:github, pr), body: pr["body"] || "", commit_sha: get_in(pr, ["head", "sha"])}}
    else
      {_, body, _} -> {:error, "failed to fetch pull request: #{Jason.encode!(body)}"}
      err -> err
    end
  end

  def slug(url) do
    with %URI{path: "/" <> path} <- URI.parse(url),
         [owner, repo | _] <- String.split(path, "/") do
      {:ok, "#{owner}/#{String.trim_trailing(repo, ".git")}"}
    else
      _ -> {:error, "could not parse github url"}
    end
  end

  def commit_status(%ScmConnection{} = conn, %PullRequest{url: url}, id, status, attrs) do
    with {:ok, owner, repo, _} <- get_pull_id(url),
         {:ok, client} <- client(conn) do
      {status, body} = to_commit_status(status)

      do_status(client, owner, repo, id, Map.merge(body, %{
        status: status,
        head_sha: attrs.sha,
        details_url: attrs.url,
        name: attrs.name,
        output: %{title: attrs.description, summary: Map.get(attrs, :summary, "")},
      }))
      |> case do
        {_, %{"id" => id}, _} -> {:ok, "#{id}"}
        {_, body, _} -> {:error, "failed to create commit status: #{Jason.encode!(body)}"}
      end
    end
  end

  defp do_status(client, owner, repo, nil, body), do: Tentacat.post("repos/#{owner}/#{repo}/check-runs", client, body)
  defp do_status(client, owner, repo, id, body), do: Tentacat.patch("repos/#{owner}/#{repo}/check-runs/#{id}", client, body)

  defp to_commit_status(:queued), do: {:pending, %{}}
  defp to_commit_status(:failed), do: {:completed, %{completed_at: Timex.now(), conclusion: :failure}}
  defp to_commit_status(:successful), do: {:completed, %{completed_at: Timex.now(), conclusion: :success}}
  defp to_commit_status(:cancelled), do: {:completed, %{completed_at: Timex.now(), conclusion: :cancelled}}
  defp to_commit_status(:pending_approval), do: {:completed, %{completed_at: Timex.now(), conclusion: :success}}
  defp to_commit_status(_), do: {:in_progress, %{started_at: Timex.now()}}

  defp pr_content(pr), do: "#{pr["head"]["ref"]}\n#{pr["title"]}\n#{pr["body"] || ""}"

  defp maybe_add_labels(client, owner, repo, id, [_ | _] = labels) when not is_nil(id) do
    Tentacat.Issues.Labels.add(client, owner, repo, id, labels)
  end
  defp maybe_add_labels(_, _, _, _, _), do: :ok

  defp to_files(client, url, pr, files) do
    Enum.map(files, fn f ->
      %File{
        url: url,
        repo: to_repo_url(url),
        title: pr["title"],
        contents: get_content(client, f["contents_url"]),
        filename: f["filename"],
        sha: f["sha"],
        patch: f["patch"],
        base: get_in(pr, ~w(base ref)),
        head: get_in(pr, ~w(head ref))
      }
    end)
    |> Enum.filter(&File.valid?/1)
  end

  defp get_content(%Tentacat.Client{auth: auth, request_options: opts}, url) when is_binary(url) do
    headers = [{"authorization", "Token #{auth.access_token}"}]
    with {:ok, %Req.Response{status: 200, body: content}} <- Req.get(url, [headers: headers, decode_body: false, retry: false] ++ Console.Utils.HTTP.req_options(opts || [])),
         {:ok, %{"content" => content}} <- Jason.decode(content) do
      String.split(content)
      |> Enum.map(fn line ->
        case Base.decode64(line) do
          {:ok, l} -> l
          _ -> nil
        end
      end)
      |> Enum.join("")
    else
      _ -> nil
    end
  end
  defp get_content(_, _), do: nil

  defp identifier(%PrAutomation{identifier: id}) when is_binary(id) do
    case String.split(id, "/") do
      [owner, repo] -> {:ok, owner, repo}
      _ -> {:error, "could not parse repo identifier #{id}"}
    end
  end

  defp client(pr) do
    case url_and_token(pr, :pass) do
      {:ok, url, nil} -> fetch_app_token(url, pr)
      {:ok, :pass, token} -> {:ok, Tentacat.Client.new(%{access_token: token})}
      {:ok, url, token} -> {:ok, Tentacat.Client.new(%{access_token: token}, url)}
      err -> err
    end
    |> add_opts(request_options(pr) ++ @http_options)
  end

  defp fetch_app_token(url, %PrAutomation{connection: %ScmConnection{} = conn}),
    do: fetch_app_token(url, conn)
  defp fetch_app_token(url, %ScmConnection{github: %{app_id: app_id, installation_id: inst_id, private_key: pk}} = conn),
    do: Github.gh_client(url, app_id, inst_id, pk, request_options(conn))
  defp fetch_app_token(_, _), do: {:error, "could not find github app credentials on this connection"}

  defp owner(%{"user" => %{"login" => owner}}), do: owner
  defp owner(_), do: nil

  defp add_opts({:ok, %Tentacat.Client{request_options: prev} = client}, [_ | _] = opts),
    do: {:ok, %{client | request_options: opts ++ prev}}
  defp add_opts(pass, _), do: pass

  defp request_options(%PrAutomation{connection: %ScmConnection{} = conn}), do: request_options(conn)
  defp request_options(%ScmConnection{proxy: %ScmConnection.Proxy{enabled: enabled, url: url}})
    when enabled != false and is_binary(url),
    do: [proxy: url]
  defp request_options(_), do: []

  defp state(%{"merged" => true}), do: :merged
  defp state(%{"state" => "closed", "merged_at" => merged}) when not is_nil(merged), do: :merged
  defp state(%{"state" => "closed"}), do: :closed
  defp state(_), do: :open

  defp to_repo_url(url) do
    case String.split(url, "/pull") do
      [repo | _] -> "#{repo}.git"
      _ -> url
    end
  end

  defp get_pull_id(url) do
    with %URI{path: "/" <> path} <- URI.parse(url),
         [owner, repo, "pull", number] <- String.split(path, "/") do
      {:ok, owner, repo, number}
    else
      _ -> {:error, "could not parse github url"}
    end
  end

  defp add_inline_comments(_, _, _, _, []), do: :ok

  defp add_inline_comments(client, owner, repo, number, comments) do
    body = %{
      "event" => "COMMENT",
      "comments" => Enum.map(comments, &inline_comment/1)
    }

    case Tentacat.Pulls.Reviews.create(client, owner, repo, number, body) do
      {_, %{"id" => _}, _} -> :ok
      {_, response, _} -> {:error, "failed to create inline review: #{Jason.encode!(response)}"}
    end
  end

  defp inline_comment(%Review.Comment{} = comment) do
    %{
      body: Review.inline_body(comment),
      path: comment.filename,
      line: comment.end_line || comment.line,
      side: "RIGHT"
    }
    |> maybe_start_line(comment)
  end

  defp upsert_summary(client, owner, repo, number, id, review) do
    body = %{body: Review.summary(review)}

    case id do
      id when is_binary(id) ->
        Tentacat.patch("repos/#{owner}/#{repo}/issues/comments/#{id}", client, body)

      _ ->
        Tentacat.post("repos/#{owner}/#{repo}/issues/#{number}/comments", client, body)
    end
    |> case do
      {_, %{"id" => id}, _} -> {:ok, "#{id}"}
      {_, response, _} -> {:error, "failed to upsert review summary: #{Jason.encode!(response)}"}
    end
  end

  defp maybe_start_line(body, %Review.Comment{line: start, end_line: finish})
       when is_integer(finish) and start < finish,
       do: Map.merge(body, %{start_line: start, start_side: "RIGHT"})
  defp maybe_start_line(body, _), do: body
end
