defmodule Console.Deployments.Pr.Impl.Gitlab do
  import Console.Deployments.Pr.Utils
  alias Console.Deployments.Pr.{File, Review}
  alias Console.Schema.{PrAutomation, PullRequest, ScmWebhook, ScmConnection}
  require Logger

  @behaviour Console.Deployments.Pr.Dispatcher

  @gitlab_api_url "https://gitlab.com"

  defmodule Connection do
    defstruct [:host, :token]

    def new(host, token), do: {:ok, %__MODULE__{host: host, token: token}}

    def headers(%__MODULE__{token: token}) do
      [{"PRIVATE-TOKEN", token}, {"Content-Type", "application/json"}]
    end
  end

  def create(%PrAutomation{} = pr, branch, ctx, labels \\ []) do
    with {:ok, conn} <- connection(pr),
         {:ok, title, body} <- description(pr, ctx) do
      title = if pr.draft, do: "Draft: #{title}", else: title
      post(conn, "/api/v4/projects/#{uri_encode(pr.identifier)}/merge_requests", Map.merge(%{
        source_branch: branch,
        target_branch: pr.branch || "master",
        title: title,
        description: body,
        allow_collaboration: true,
      }, if(labels != [], do: %{labels: Enum.join(labels, ",")}, else: %{})))
      |> case do
        {:ok, %{"web_url" => url} = mr} ->
          target = pr.branch || "master"
          {:ok, %{title: title, ref: branch, body: body, url: url, base: target, owner: owner(mr)}}
        err -> err
      end
    end
  end

  def webhook(%ScmConnection{} = conn, %ScmWebhook{owner: owner, hmac: hmac} = hook) do
    with {:ok, conn} <- connection(conn) do
      post(conn, "/api/v4/groups/#{uri_encode(owner)}/hooks", %{
        url: ScmWebhook.url(hook),
        merge_requests_events: true,
        token: hmac,
      })
      |> case do
        {:ok, _} -> :ok
        err -> err
      end
    end
  end

  def pr(%{"object_attributes" => %{"url" => url} = mr}) do
    attrs = Map.merge(%{
      status: state(mr),
      ref: mr["source_branch"],
      base: mr["target_branch"],
      title: mr["title"],
      body: mr["description"]
    }, pr_associations(mr_content(mr)))
    |> add_approver(mr)
    |> Console.drop_nils()

    {:ok, url, attrs}
  end
  def pr(_), do: :ignore

  def review(conn, %PullRequest{url: url} = pr, body) do
    with {:ok, project, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn) do
      encoded = uri_encode(project)
      case pr do
        %PullRequest{comment_id: id} when is_binary(id) ->
          put(conn, Path.join(["/api/v4/projects", encoded, "merge_requests", number, "notes", id]), %{
            body: filter_ansi(body)
          })
        _ ->
          post(conn, Path.join(["/api/v4/projects", encoded, "merge_requests", number, "notes"]), %{
            body: filter_ansi(body)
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
         {:ok, project, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn),
         :ok <- add_inline_comments(conn, project, number, review.comments) do
      {:ok, id}
    end
  end

  def files(conn, url) do
    with {:ok, project, number} <- get_pull_id(url),
         {:ok, pr_conn} <- connection(conn),
         {:ok, mr_info} <- get_mr_info(pr_conn, project, number) do

      res_list = Enum.map(mr_info["changes"], fn change ->
        sha = mr_info["sha"]
        file_contents = get_file_contents_from_commit(pr_conn, project, change["new_path"], sha)

        %File{
          url: url,                              # MR URL
          repo: get_repo_url(url),               # Repository URL
          title: mr_info["title"],               # MR title
          contents: file_contents,               # File contents
          filename: change["new_path"],          # File path
          sha: sha,                              # Commit SHA
          patch: change["diff"],                 # The diff/patch
          base: mr_info["target_branch"],        # Target branch
          head: mr_info["source_branch"]         # Source branch
        }
      end)
      |> Enum.filter(&File.valid?/1)
      {:ok, res_list}
    else
      {:error, reason} ->
        Logger.info("failed to list pr files #{inspect(reason)}")
        {:error, reason}
    end
  end

  def approve(conn, %PullRequest{url: url}, _) do
    with {:ok, project, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn) do
      Path.join(["/api/v4/projects", uri_encode(project), "merge_requests", number, "approve"])
      |> then(&post(conn, &1, %{}))
      |> case do
        {:ok, %{"id" => id}} -> {:ok, "#{id}"}
        err -> err
      end
    end
  end

  def commit_status(conn, %PullRequest{url: url}, _, status, attrs) do
    with {:ok, project, _} <- get_pull_id(url),
         {:ok, conn} <- connection(conn),
         {:ok, _} <-
           post(conn, "/api/v4/projects/#{uri_encode(project)}/statuses/#{attrs.sha}", %{
             state: commit_status_state(status),
             target_url: attrs.url,
             name: attrs.name,
             description: attrs.description
           }) do
      {:ok, attrs.name}
    end
  end

  defp commit_status_state(:successful), do: "success"
  defp commit_status_state(:failed), do: "failed"
  defp commit_status_state(:cancelled), do: "canceled"
  defp commit_status_state(:queued), do: "pending"
  defp commit_status_state(_), do: "running"

  def pr_info(url) do
    with {:ok, project, number} <- get_pull_id(url) do
      case String.split(project, "/", trim: true) do
        [group, repo] ->
          {:ok, %{group: group, repo: repo, project: project, number: number}}

        [group | rest] ->
          {:ok, %{group: group, repo: List.last(rest), project: project, number: number}}
      end
    end
  end

  def pr_details(conn, url) do
    with {:ok, project, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn),
         {:ok, %{"title" => title} = pr} <-
           get(conn, "/api/v4/projects/#{uri_encode(project)}/merge_requests/#{number}") do
      {:ok, %{title: title, target: Console.Deployments.Pr.Target.from_pr(:gitlab, pr), body: pr["description"] || "", commit_sha: pr["sha"]}}
    end
  end

  def slug(url), do: project_path(url)

  def merge(conn, %PullRequest{url: url}) do
    with {:ok, project, number} <- get_pull_id(url),
         {:ok, conn} <- connection(conn) do
      Path.join(["/api/v4/projects", uri_encode(project), "merge_requests", number, "merge"])
      |> then(&put(conn, &1, %{squash: true, auto_merge: true}))
      |> case do
        {:ok, %{"id" => id}} -> {:ok, "#{id}"}
        err -> err
      end
    end
  end

  defp mr_content(mr), do: "#{mr["branch"]}\n#{mr["title"]}\n#{mr["description"]}"

  defp add_approver(attrs, %{"approvers" => [%{"username" => username}]}),
    do: Map.put(attrs, :approver, username)
  defp add_approver(attrs, _), do: attrs

  defp post(conn, url, body) do
    api_url(conn, url)
    |> Req.post(headers: Connection.headers(conn), body: Jason.encode!(body), decode_body: false, retry: false)
    |> handle_response()
  end

  defp put(conn, url, body) do
    api_url(conn, url)
    |> Req.put(headers: Connection.headers(conn), body: Jason.encode!(body), decode_body: false, retry: false)
    |> handle_response()
  end

  defp get(conn, url) do
    api_url(conn, url)
    |> Req.get(headers: Connection.headers(conn), decode_body: false, retry: false)
    |> handle_response()
  end

  defp handle_response({:ok, %Req.Response{status: code, body: body}})
    when code >= 200 and code < 300 and body in ["", nil], do: {:ok, %{}}
  defp handle_response({:ok, %Req.Response{status: code, body: body}})
    when code >= 200 and code < 300, do: Jason.decode(body)
  defp handle_response({:ok, %Req.Response{body: body}}), do: {:error, "gitlab request failed: #{body}"}
  defp handle_response({:error, %Req.TransportError{reason: reason}}), do: {:error, "gitlab request failed: #{inspect(reason)}"}
  defp handle_response(_), do: {:error, "unknown gitlab error"}

  defp state(%{"state" => "merged"}), do: :merged
  defp state(%{"state" => "closed"}), do: :closed
  defp state(_), do: :open

  defp owner(%{"author" => %{"username" => owner}}), do: owner
  defp owner(_), do: nil

  defp connection(conn) do
    with {:ok, url, token} <- url_and_token(conn, @gitlab_api_url),
      do: Connection.new(url, token)
  end

  defp uri_encode(str), do: URI.encode(str, & &1 != ?/ and URI.char_unescaped?(&1))

  defp get_pull_id(url) do
    with %URI{path: "/" <> path} <- URI.parse(url),
         [project_path, mr_path] <- String.split(path, "/-/"),
         ["merge_requests", number] <- String.split(mr_path, "/", trim: true),
         {:ok, project} <- normalize_project_path(project_path) do
      {:ok, project, number}
    else
      %URI{} -> {:error, "Invalid GitLab merge request URL: missing or invalid path"}
      _ -> {:error, "Invalid GitLab merge request URL: invalid format"}
    end
  end

  def get_mr_info(conn, project, mr_iid) do
    get(conn, "/api/v4/projects/#{uri_encode(project)}/merge_requests/#{mr_iid}/changes")
  end

  # Add this helper function to get repo URL (similar to GitHub's to_repo_url)
  defp get_repo_url(url) do
    case String.split(url, "/-/merge_requests") do
      [repo | _] -> "#{repo}.git"
      _ -> url
    end
  end

  defp get_file_contents_from_commit(conn, project, file_path, sha) do
    encoded_file_path = URI.encode_www_form(file_path)
    case get(conn, "/api/v4/projects/#{uri_encode(project)}/repository/files/#{encoded_file_path}?ref=#{sha}") do
      {:ok, %{"content" => content}} ->
        content
      _err -> nil
    end
  end

  defp project_path(url) when is_binary(url) do
    with %URI{path: path} when is_binary(path) <- URI.parse(url) do
      path
      |> String.trim_leading("/")
      |> String.split("/-/", parts: 2)
      |> List.first()
      |> normalize_project_path()
    else
      _ -> {:error, "could not parse gitlab url"}
    end
  end

  defp normalize_project_path(path) when is_binary(path) do
    path
    |> String.split("/", trim: true)
    |> Enum.join("/")
    |> String.trim_trailing(".git")
    |> case do
      "" -> {:error, "could not parse gitlab url"}
      project -> {:ok, project}
    end
  end
  defp normalize_project_path(_), do: {:error, "could not parse gitlab url"}

  defp api_url(%Connection{host: host}, url) do
    String.trim_trailing(host, "/api/v4")
    |> Path.join(url)
  end

  defp add_inline_comments(_, _, _, []), do: :ok

  defp add_inline_comments(conn, project, number, comments) do
    encoded = uri_encode(project)

    with {:ok, [version | _]} <-
           get(conn, "/api/v4/projects/#{encoded}/merge_requests/#{number}/versions"),
         :ok <- create_draft_notes(conn, encoded, number, version, comments),
         {:ok, _} <-
           post(
             conn,
             "/api/v4/projects/#{encoded}/merge_requests/#{number}/draft_notes/bulk_publish",
             %{}
           ) do
      :ok
    else
      {:ok, []} -> {:error, "could not find merge request diff version"}
      error -> error
    end
  end

  defp create_draft_notes(conn, project, number, version, comments) do
    Enum.reduce_while(comments, :ok, fn %Review.Comment{} = comment, :ok ->
      body = %{
        note: Review.inline_body(comment),
        position: %{
          position_type: "text",
          base_sha: version["base_commit_sha"],
          start_sha: version["start_commit_sha"],
          head_sha: version["head_commit_sha"],
          old_path: comment.filename,
          new_path: comment.filename,
          new_line: comment.line
        }
      }

      case post(conn, "/api/v4/projects/#{project}/merge_requests/#{number}/draft_notes", body) do
        {:ok, %{"id" => _}} -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end
end
