defmodule Console.Deployments.Pr.Impl.BitBucketDatacenter do
  import Console.Deployments.Pr.Utils
  alias Console.Deployments.Pr.Review
  alias Console.Schema.{PullRequest, ScmConnection, PrAutomation}
  require Logger

  @behaviour Console.Deployments.Pr.Dispatcher

  defmodule Connection do
    defstruct [:host, :token]

    def new(host, token), do: %__MODULE__{host: host, token: token}

    def headers(%__MODULE__{token: token}) do
      [
        {"Authorization", "Bearer #{token}"},
        {"Content-Type", "application/json"},
        {"Accept", "application/json;charset=UTF-8"}
      ]
    end
  end

  def create(pr, branch, ctx, _labels \\ []) do
    with {:ok, conn} <- connection(pr),
         {:ok, project, slug} <- parse_identifier(pr.identifier),
         {:ok, title, body} <- description(pr, ctx) do
      base_branch = pr.branch || "master"
      post(conn, "/projects/#{project}/repos/#{slug}/pull-requests", %{
        fromRef: %{
          id: "refs/heads/#{branch}"
        },
        toRef: %{
          id: "refs/heads/#{base_branch}"
        },
        title: title,
        description: body,
      } |> Map.merge(if(pr.draft, do: %{draft: true}, else: %{})), "1.0")
      |> case do
        {:ok, %{"id" => id} = mr} ->
          {:ok, %{
            title: title,
            ref: branch,
            body: body,
            url: to_url(conn, project, slug, id),
            base: base_branch,
            owner: owner(mr)
          }}
        err -> err
      end
    end
  end

  def webhook(_, _), do: :ok

  def pr(%{"pullRequest" => %{} = pr}) do
    with {:ok, url} <- pr_url(pr) do
      attrs = Map.merge(%{
        status: state(pr),
        ref: get_in(pr, ["fromRef", "displayId"]),
        base: bbdc_pr_base(pr),
        title: pr["title"],
        body: pr["description"]
      }, pr_associations(pr_content(pr)))
      |> Console.drop_nils()

      {:ok, url, attrs}
    else
      _ -> :ignore
    end
  end
  def pr(%{"pullrequest" => %{} = pr}) do
    with {:ok, url} <- pr_url(pr) do
      attrs = Map.merge(%{
        status: state(pr),
        ref: get_in(pr, ["source", "branch", "name"]),
        base: bbdc_pr_base(pr),
        title: pr["title"],
        body: get_in(pr, ["summary", "raw"]) || pr["description"]
      }, pr_associations(pr_content(pr)))
      |> Console.drop_nils()

      {:ok, url, attrs}
    else
      _ -> :ignore
    end
  end
  def pr(_), do: :ignore

  defp pr_content(pr), do: "#{pr_ref(pr)}\n#{pr["title"]}\n#{pr_body(pr)}"

  defp pr_ref(%{"fromRef" => %{"displayId" => display_id}}) when is_binary(display_id), do: display_id
  defp pr_ref(%{"source" => %{"branch" => %{"name" => name}}}) when is_binary(name), do: name
  defp pr_ref(_), do: ""

  defp pr_body(%{"description" => description}) when is_binary(description), do: description
  defp pr_body(%{"summary" => %{"raw" => raw}}) when is_binary(raw), do: raw
  defp pr_body(_), do: ""

  defp pr_url(%{"links" => %{"self" => [%{"href" => url} | _]}}) when is_binary(url), do: {:ok, url}
  defp pr_url(%{"links" => %{"self" => %{"href" => url}}}) when is_binary(url), do: {:ok, url}
  defp pr_url(%{"links" => %{"html" => %{"href" => url}}}) when is_binary(url), do: {:ok, url}
  defp pr_url(_), do: :error

  defp bbdc_pr_base(pr) do
    get_in(pr, ["toRef", "displayId"]) ||
      get_in(pr, ["destination", "branch", "name"])
  end

  def review(conn, %PullRequest{url: url} = pr, body) do
    with {:ok, project, slug, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn) do
      case pr do
        %PullRequest{comment_id: id} when is_binary(id) ->
          update_comment(conn, project, slug, number, id, body)

        _ ->
          post(conn, Path.join(["/projects", project, "repos", slug, "pull-requests", number, "comments"]), %{
            severity: "NORMAL",
            state: "OPEN",
            text: filter_ansi(body),
          })
      end
      |> case do
        {:ok, %{"id" => id}} -> {:ok, "#{id}"}
        err -> err
      end
    end
  end

  def agent_review(conn, %PullRequest{url: url} = pr, %Review{} = review) do
    with {:ok, id} <- review(conn, pr, Review.summary(review)),
         {:ok, project, slug, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn),
         :ok <- add_inline_comments(conn, project, slug, number, review.comments) do
      {:ok, id}
    end
  end

  def files(_, _), do: {:ok, []}

  def approve(conn, %PullRequest{url: url}, _) do
    with {:ok, project, slug, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn),
         {:ok, user_slug} <- user_slug(conn) do
      Path.join(["/projects", project, "repos", slug, "pull-requests", number, "participants", user_slug])
      |> then(&put(conn, &1, %{"status" => "APPROVED"}))
      |> case do
        {:ok, %{"id" => id}} -> {:ok, "#{id}"}
        err -> err
      end
    end
  end

  def slug(url) do
    with %URI{path: "/scm/" <> path} <- URI.parse(url),
         [owner, repo | _] <- String.split(path, "/") do
      {:ok, "#{owner}/#{String.trim_trailing(repo, ".git")}"}
    else
      _ -> {:error, "could not parse bitbucket url"}
    end
  end

  def commit_status(scm_conn, %PullRequest{url: url}, id, status, attrs) do
    with {:ok, project, slug, _} <- get_pull_id(url),
         {:ok, conn} <- connection(scm_conn) do
      key = id || "plural-agent-review"

      post(conn, "/projects/#{project}/repos/#{slug}/commits/#{attrs.sha}/builds", %{
        key: key,
        state: commit_status_state(status),
        url: attrs.url,
        name: attrs.name,
        description: attrs.description
      })
      |> case do
        {:ok, _} -> {:ok, key}
        error -> error
      end
    end
  end

  defp commit_status_state(:successful), do: "SUCCESSFUL"
  defp commit_status_state(:failed), do: "FAILED"
  defp commit_status_state(:cancelled), do: "CANCELLED"
  defp commit_status_state(_), do: "INPROGRESS"

  def merge(conn, %PullRequest{url: url}) do
    with {:ok, project, slug, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn) do
      Path.join(["/projects", project, "repos", slug, "pull-requests", number, "merge"])
      |> then(&post(conn, &1, %{}))
      |> case do
        {:ok, %{"id" => id}} -> {:ok, "#{id}"}
        err -> err
      end
    end
  end

  def pr_info(url) do
    with {:ok, project, repo, number} <- get_pull_id(url),
      do: {:ok, %{project: project, repo: repo, number: number}}
  end

  def pr_details(scm_conn, url) do
    with {:ok, project, repo, number} <- get_pull_id(url),
         {:ok, conn} <- connection(scm_conn),
         {:ok, %{"title" => title} = pr} <-
           get(conn, "/projects/#{project}/repos/#{repo}/pull-requests/#{number}") do
      {:ok,
       %{
         title: title, target: Console.Deployments.Pr.Target.from_datacenter(scm_conn, pr),
         body: pr["description"] || "",
         commit_sha: get_in(pr, ["fromRef", "latestCommit"])
       }}
    end
  end

  defp post(conn, path, body) do
    url(conn, path)
    |> Req.post(request_options(conn, body: Jason.encode!(body)))
    |> handle_response()
  end
  defp post(conn, path, body, api_version) do
    url(conn, path, api_version)
    |> Req.post(request_options(conn, body: Jason.encode!(body)))
    |> handle_response()
  end

  defp put(conn, path, body) do
    url(conn, path)
    |> Req.put(request_options(conn, body: Jason.encode!(body)))
    |> handle_response()
  end

  defp get(conn, path) do
    url(conn, path)
    |> Req.get(request_options(conn))
    |> handle_response()
  end

  defp request_options(conn, opts \\ []) do
    Keyword.merge(
      [
        headers: Connection.headers(conn),
        decode_body: false,
        retry: false,
        redirect: true,
        redirect_trusted: true
      ],
      opts
    )
  end

  defp handle_response({:ok, %Req.Response{status: code, body: body}})
    when code >= 200 and code < 300 and body in ["", nil], do: {:ok, %{}}
  defp handle_response({:ok, %Req.Response{status: code, body: body}})
    when code >= 200 and code < 300, do: Jason.decode(body)
  defp handle_response({:ok, %Req.Response{body: body}}), do: {:error, "bitbucket request failed: #{body}"}
  defp handle_response(_), do: {:error, "unknown bitbucket error"}

  defp state(%{"state" => "MERGED"}), do: :merged
  defp state(%{"state" => "DECLINED"}), do: :closed
  defp state(%{"state" => "SUPERSEDED"}), do: :closed
  defp state(_), do: :open

  defp owner(%{"author" => %{"user" => %{"emailAddress" => email}}}), do: email
  defp owner(_), do: nil

  defp url(%Connection{host: host}, path) when is_binary(host) do
    url(%Connection{host: host}, path, "latest")
  end
  defp url(%Connection{host: host}, path, api_version) when is_binary(host) do
    Path.join([base_url(host), "rest/api/#{api_version}", path])
  end

  defp connection(%PrAutomation{connection: %ScmConnection{} = conn}), do: connection(conn)
  defp connection(%ScmConnection{api_url: url, token: token})
    when is_binary(token) and is_binary(url), do: {:ok, Connection.new(url, token)}
  defp connection(%ScmConnection{base_url: url, token: token})
    when is_binary(token) and is_binary(url), do: {:ok, Connection.new(url, token)}
  defp connection(_),
    do: {:error, "Bitbucket datacenter connection improperly configured, must include a token and either a base url or api url"}

  defp parse_identifier(%PrAutomation{identifier: identifier}), do: parse_identifier(identifier)
  defp parse_identifier(identifier) when is_binary(identifier) do
    case String.split(identifier, "/") do
      [project, slug] -> {:ok, project, slug}
      _ -> {:error, "could not parse bitbucket datacenter identifier: #{identifier}, should be in format <project>/<slug>"}
    end
  end

  defp get_pull_id(url) do
    with %URI{path: "/" <> path} <- URI.parse(url),
         parts <- String.split(path, "/", trim: true) do
      case parts do
        ["projects", project, "repos", repo, "pull-requests", pr_id] ->
          {:ok, project, repo, pr_id}

        [project, repo, "pull-requests", pr_id] ->
          {:ok, project, repo, pr_id}

        _ ->
          {:error, "could not parse bitbucket url"}
      end
    else
      _ -> {:error, "could not parse bitbucket url"}
    end
  end

  defp to_url(%Connection{host: host}, project, slug, id) do
    Path.join([base_url(host), "projects", project, "repos", slug, "pull-requests", "#{id}"])
  end

  defp base_url(host) do
    host
    |> String.trim_trailing("/")
    |> String.trim_trailing("/rest/api/latest")
    |> String.trim_trailing("/rest/api/1.0")
  end

  defp user_slug(%ScmConnection{bitbucket_datacenter: %{user_slug: user_slug}})
    when is_binary(user_slug), do: {:ok, user_slug}
  defp user_slug(_), do: {:error, "could not determine user slug"}

  defp add_inline_comments(conn, project, slug, number, comments) do
    path = Path.join([
      "/projects",
      project,
      "repos",
      slug,
      "pull-requests",
      number,
      "comments"
    ])

    Enum.reduce_while(comments, :ok, fn %Review.Comment{} = comment, :ok ->
      body = %{
        severity: "NORMAL",
        state: "OPEN",
        text: Review.inline_body(comment),
        anchor: %{
          diffType: "EFFECTIVE",
          path: comment.filename,
          line: comment.line,
          lineType: "ADDED",
          fileType: "TO"
        }
      }

      case post(conn, path, body) do
        {:ok, %{"id" => _}} -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp update_comment(conn, project, slug, number, id, body) do
    path =
      Path.join([
        "/projects",
        project,
        "repos",
        slug,
        "pull-requests",
        number,
        "comments",
        id
      ])

    with {:ok, %{"version" => version}} <- get(conn, path) do
      put(conn, path, %{text: filter_ansi(body), version: version})
    end
  end
end
