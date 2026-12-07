defmodule Console.Devboxes.PullRequests do
  @moduledoc """
  One-click pull requests from a devbox instance: the user only picks a checkout.  The box writes the title, body and
  commit message from the changes it holds, branches, commits and pushes (`Control.prepare_pull_request`), then
  console opens the pull request like the devbox MCP's `create_pull_request` does.

  The text comes from console's AI proxy (the primary provider's tool model) when console AI is on, otherwise from
  the CLI of an agent the instance bills to a subscription, otherwise a template.  It runs in the background and
  publishes each `Job` on `devbox_instances:<id>:pull_request_jobs`.
  """
  import Console.Deployments.Policies
  import Console.Services.Base, only: [handle_notify: 2]
  import Console.Deployments.Pr.Git, only: [backfill_token: 1]
  require EEx
  alias Console.PubSub
  alias Console.Repo
  alias Console.Deployments.Agents
  alias Console.Deployments.Pr.{Dispatcher, Git}
  alias Console.Devboxes
  alias Console.Devboxes.{Billing, Control, Credentials, Error, Ingest, ProxyModels}
  alias Console.Schema.{AgentRun, DevboxInstance, DevboxInstanceSession, PullRequest, ScmConnection, User}

  defmodule Job do
    @moduledoc "A pull request being prepared for one checkout.  Never stored."
    @type t :: %__MODULE__{}
    defstruct [:id, :instance_id, :repository, :status, :url, :title, :error, :writer]
  end

  @headless ~w(claude codex)a

  @doc """
  Starts preparing a pull request for a checkout of a live instance and returns the running job.
  """
  @spec create(binary, map, User.t) :: {:ok, Job.t} | Console.error
  def create(instance_id, %{repository: repository} = attrs, %User{} = user) do
    with {:ok, inst} <- allow(Devboxes.get_instance!(instance_id), user, :pr),
         {:ok, inst} <- Devboxes.ensure_live(inst),
         {:ok, thread} <- thread(inst, attrs[:thread_id]),
         {:ok, _} <- managed_run(inst, thread, user) do
      job = %Job{id: Ecto.UUID.generate(), instance_id: inst.id, repository: repository, status: :running}
      __MODULE__.spawn_job(fn -> run(job, inst, thread) end)
      publish(job)
    end
  end

  @doc false
  def spawn_job(fun), do: Task.Supervisor.start_child(Console.Devboxes.TaskSupervisor, fun)

  @doc false
  @spec run(Job.t, DevboxInstance.t, DevboxInstanceSession.t | nil) :: {:ok, Job.t}
  def run(%Job{} = job, %DevboxInstance{} = inst, thread) do
    with {:ok, run} <- managed_run(inst, thread),
         opts = Map.merge(writer(inst, thread), prepare_options(run, thread, job.repository)),
         {:ok, prepared} <- Control.prepare_pull_request(inst, opts),
         {:ok, pr} <- Ingest.create_devbox_pr(inst, thread, pr_attributes(prepared), %{source: :devbox, metadata: %{writer: prepared[:writer]}}) do
      publish(%{job | status: :succeeded, url: pr.url, title: pr.title, writer: prepared[:writer]})
    else
      err -> publish(%{job | status: :failed, error: message(err)})
    end
  end

  defp prepare_options(nil, thread, repo), do: %{repository: repo, thread_id: thread && thread.id}
  defp prepare_options(run, _, repo) do
    %{repository: repo, thread_id: run.devbox_instance_session_id, expected_remote_url: run.repository,
      base_branch: run.branch, head_branch: push_branch(run)}
  end

  @doc "Checks the bound agent run before a native git push or a devbox MCP pull request."
  def managed_run(%DevboxInstance{id: id}, thread, actor \\ nil, source \\ :devbox) do
    case Repo.get_by(AgentRun, runner_type: :devbox, devbox_instance_id: id) do
      nil -> {:ok, nil}
      run ->
        with :ok <- authorize_user(run, actor),
             :ok <- authorize_thread(run, thread, source),
             :ok <- writable_run(run),
          do: Agents.ensure_pr_approved(run)
    end
  end

  defp authorize_user(_, nil), do: :ok
  defp authorize_user(run, user), do: with({:ok, _} <- allow(run, user, :pr), do: :ok)

  defp authorize_thread(%AgentRun{devbox_instance_session_id: nil}, _, _), do: {:error, "the agent run has no bound thread"}
  defp authorize_thread(_, nil, :mcp), do: {:error, "managed pull requests require the bound thread"}
  defp authorize_thread(_, nil, _), do: :ok
  defp authorize_thread(%AgentRun{devbox_instance_id: iid, devbox_instance_session_id: tid}, %DevboxInstanceSession{instance_id: iid, id: tid}, _), do: :ok
  defp authorize_thread(_, _, _), do: {:error, "the thread does not belong to this agent run"}

  defp writable_run(%AgentRun{mode: :write, followup: false, status: status}) when status in [:running, :pending_approval, :babysitting], do: :ok
  defp writable_run(_), do: {:error, "only an active write-mode agent run can create a new pull request"}

  def push_branch(%{head_branch: head}) when is_binary(head), do: head
  def push_branch(run), do: "devbox/run-#{run.id}"

  @doc "Checks that the PR assigned to a review or follow-up belongs to the selected checkout."
  def validate_followup_repository(_, _, nil), do: :ok
  def validate_followup_repository(box, repository, url) do
    with %URI{scheme: "https", host: host, userinfo: nil, path: path} when is_binary(host) and is_binary(path) <- URI.parse(url),
         %ScmConnection{} = conn <- Credentials.scm_connection(box, repository),
         {:ok, _} <- Dispatcher.pr_info(conn, url),
         [prefix, ""] <- Regex.split(~r{/(?:pull|pull-requests|-/merge_requests|pullrequest)/[1-9]\d*/?$}i, path),
         expected = Git.normalize_url(repository),
         true <- expected in pr_repository_paths(conn.type, host, prefix) do
      :ok
    else
      _ -> {:error, "the assigned pull request must belong to the agent run repository"}
    end
  end

  defp pr_repository_paths(:bitbucket_datacenter, host, prefix) do
    case String.split(prefix, "/", trim: true) do
      ["projects", project, "repos", repo] -> ["#{host}/scm/#{project}/#{repo}", "#{host}/#{project}/#{repo}"]
      _ -> [host <> prefix]
    end
  end
  defp pr_repository_paths(_, host, prefix), do: [host <> prefix]

  @doc "Authorizes a managed git push against the current run before its gateway forwards it."
  def authorize_push(id, repository, branch, %Console.Schema.Cluster{} = cluster) when is_binary(repository) and is_binary(branch) do
    with {:ok, _} <- Ingest.owned(id, cluster),
         %AgentRun{mode: :write, status: status, devbox_instance_session_id: tid} = run when is_binary(tid) and status in [:running, :babysitting, :pending_approval] <-
           Repo.get_by(AgentRun, runner_type: :devbox, devbox_instance_id: id),
         true <- Git.normalize_url(run.repository) == Git.normalize_url(repository) && push_branch(run) == branch && branch != run.branch,
         {:ok, _} <- Agents.ensure_pr_approved(run) do
      {:ok, %{}}
    else
      {:error, _} = err -> err
      _ -> {:error, "this push is outside the agent run's permitted repository, branch or mode"}
    end
  end

  def validate_target(nil, _), do: {:ok, nil}
  def validate_target(%AgentRun{} = run, %{repository: repo, head_branch: head, base_branch: base}) do
    cond do
      Git.normalize_url(run.repository) != Git.normalize_url(repo) -> {:error, "repository differs from the agent run"}
      run.branch && run.branch != base -> {:error, "base branch differs from the agent run"}
      push_branch(run) != head -> {:error, "head branch differs from the agent run"}
      head == base -> {:error, "the pull request needs a separate head branch"}
      true -> Agents.persist_pr_branches(run, base, head)
    end
  end

  @doc false
  def writer(%DevboxInstance{} = inst, thread) do
    case ProxyModels.writer_model() do
      model when is_binary(model) -> %{model: model}
      nil -> %{agent: subscription_agent(inst, thread)}
    end
  end

  # the thread's agent, then the instance's, then any other agent with a headless CLI billed to a subscription
  defp subscription_agent(inst, thread) do
    subscribed = for %{billing: :subscription, agent: a} <- Billing.launches(inst), a in @headless, do: a
    Enum.find([thread && thread.agent, inst.agent | subscribed], &(&1 in subscribed))
  end

  defp pr_attributes(prepared) do
    %{
      repository: "https://" <> Git.normalize_url(prepared.remote_url),
      title: prepared.title,
      body: prepared.body,
      head_branch: prepared.head_branch,
      base_branch: prepared.base_branch,
      commit_shas: [%{branch: prepared.head_branch, sha: prepared.head_sha}, %{branch: prepared.base_branch, sha: prepared.base_sha}]
    }
  end

  defp thread(_, empty) when empty in [nil, ""], do: {:ok, nil}
  defp thread(%DevboxInstance{id: id}, thread_id) do
    case Repo.get(DevboxInstanceSession, thread_id) do
      %DevboxInstanceSession{instance_id: ^id} = thread -> {:ok, thread}
      _ -> {:error, "thread #{thread_id} does not belong to this instance"}
    end
  end

  defp message({:error, msg}) when is_binary(msg), do: msg
  defp message({:error, %Ecto.Changeset{} = cs}), do: inspect(cs.errors)
  defp message({:error, _} = err) do
    case Error.control(err) do
      {:error, %{message: msg}} when is_binary(msg) -> msg
      {:error, msg} when is_binary(msg) -> msg
      _ -> "couldn't create the pull request"
    end
  end
  defp message(_), do: "couldn't create the pull request"

  @doc """
  Comments on a fresh devbox pull request with links back to the instance and session that opened it, so reviewers can
  see the prompting behind it and pick the work back up, like `Agents.pr_review/1` does for agent runs.
  """
  @spec pr_review(PullRequest.t) :: {:ok, binary} | Console.error
  def pr_review(%PullRequest{devbox_instance_id: id} = pr) when is_binary(id) do
    pr = Repo.preload(pr, [devbox_instance: :devbox, devbox_instance_session: []])
    with %DevboxInstance{devbox: devbox} = inst <- pr.devbox_instance,
         %ScmConnection{} = conn <- Credentials.scm_connection(devbox, pr.url),
         {:ok, conn} <- backfill_token(conn) do
      Dispatcher.review(conn, pr, String.trim(review_blob(review_assigns(pr, inst))))
    else
      nil -> {:error, "no scm connection found for this pull request"}
      err -> err
    end
  end
  def pr_review(_), do: {:error, "not a devbox pull request"}

  defp review_assigns(%PullRequest{devbox_instance_session: thread} = pr, %DevboxInstance{} = inst) do
    [
      devbox: cell(inst.devbox.name),
      instance: cell(inst.name),
      instance_url: instance_url(inst, %{}),
      session: thread && cell(thread.user_title || thread.title || "Untitled session"),
      session_url: thread && instance_url(inst, drop_nils(%{thread: thread.id, position: position(pr.metadata)}))
    ]
  end

  defp instance_url(%DevboxInstance{} = inst, params) do
    query = if params == %{}, do: "", else: "?" <> URI.encode_query(params)
    Console.url("/workbenches/#{inst.workbench_id}/devboxes/instances/#{inst.id}#{query}")
  end

  defp position(%{} = metadata), do: metadata[:position] || metadata["position"]
  defp position(_), do: nil

  defp drop_nils(map), do: Map.reject(map, fn {_, v} -> is_nil(v) end)

  # a pipe or newline in a title would break the table
  defp cell(text), do: text |> String.replace("|", "\\|") |> String.replace(~r/\s+/, " ")

  EEx.function_from_file(:defp, :review_blob, Path.join([:code.priv_dir(:console), "pr", "devbox_review.md.eex"]), [:assigns])

  defp publish(%Job{} = job), do: handle_notify(PubSub.DevboxPullRequestJobUpdated, job)
end
