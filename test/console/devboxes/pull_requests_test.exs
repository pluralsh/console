defmodule Console.Devboxes.PullRequestsTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.PubSub
  alias Console.Devboxes.{Control, ProxyModels, PullRequests}
  alias Console.Devboxes.PullRequests.Job

  @prepared %{
    remote_url: "git@github.com:pluralsh/console.git",
    checkout_path: "/home/dev/console",
    head_branch: "devbox/add-health",
    base_branch: "main",
    title: "Add a health check",
    body: "Adds health().",
    head_sha: "head-sha",
    base_sha: "base-sha",
    additions: 3,
    deletions: 0,
    committed: true,
    writer: "ai_proxy"
  }

  describe "#create/3" do
    test "an instance-level request checks the agent run before preparing or pushing a checkout" do
      inst = readable_instance()
      thread = insert(:devbox_instance_session, instance: inst)
      run = insert(:agent_run, user: inst.user, runner_type: :devbox, approval: true,
        devbox_instance_id: inst.id, devbox_instance_session_id: thread.id)
      reject(&PullRequests.spawn_job/1)
      assert {:error, "managed pull requests require the bound thread"} = PullRequests.managed_run(inst, nil, nil, :mcp)
      assert refetch(run).status == :running
      assert {:error, msg} = PullRequests.create(inst.id, %{repository: "console"}, inst.user)
      assert msg =~ "must be approved"
      assert refetch(run).status == :pending_approval
      head = "devbox/run-#{run.id}"
      assert {:error, _} = PullRequests.authorize_push(inst.id, run.repository, head, inst.devbox.cluster)
      assert {:ok, _} = Console.Deployments.Agents.approve_agent_run(run.id, inst.user)
      assert {:ok, %{}} = PullRequests.authorize_push(inst.id, run.repository, head, inst.devbox.cluster)
      assert {:error, _} = PullRequests.authorize_push(inst.id, run.repository, "main", inst.devbox.cluster)
      assert {:error, _} = PullRequests.authorize_push(inst.id, "https://github.com/else/where", head, inst.devbox.cluster)
      assert {:error, _} = PullRequests.authorize_push(inst.id, run.repository, head, insert(:cluster))
      assert {:ok, _} = Console.Deployments.Agents.cancel_agent_run(run.id, inst.user)
      assert {:error, _} = Console.Deployments.Agents.ensure_pr_approved(run)
      assert refetch(run).status == :cancelled
    end

    test "an assigned follow-up PR blocks creation even without a local PR record" do
      inst = readable_instance()
      thread = insert(:devbox_instance_session, instance: inst)
      insert(:agent_run, user: inst.user, runner_type: :devbox, devbox_instance_id: inst.id,
        devbox_instance_session_id: thread.id, followup: true, followup_pr_url: "https://github.com/pluralsh/console/pull/42")

      reject(&PullRequests.spawn_job/1)
      assert {:error, _} = PullRequests.create(inst.id, %{repository: "console"}, inst.user)
      assert {:error, reason} = PullRequests.managed_run(inst, thread, nil, :mcp)
      assert reason =~ "already has a pull request"
    end

    test "a managed instance can read only its recorded PRs and its active follow-up target" do
      inst = readable_instance()
      target = "https://github.com/pluralsh/console/pull/42"
      run = insert(:agent_run, user: inst.user, runner_type: :devbox, devbox_instance_id: inst.id, followup_pr_url: target)
      own = insert(:pull_request, devbox_instance_id: inst.id, agent_run_id: run.id)
      other = insert(:pull_request, devbox_instance_id: inst.id, devbox_id: inst.devbox_id)
      ingest = Console.Devboxes.Ingest
      assert {:ok, [listed]} = ingest.list_devbox_pull_requests(inst.id, nil, inst.devbox.cluster)
      assert listed.id == own.id
      assert {:ok, [%{url: ^target}]} = ingest.list_devbox_pull_requests(inst.id, target, inst.devbox.cluster)
      assert {:ok, []} = ingest.list_devbox_pull_requests(inst.id, other.url, inst.devbox.cluster)
    end

    test "managed PR creation binds the run, job and root thread even when egress reports the URL first" do
      insert(:scm_connection, default: true)
      inst = readable_instance()
      thread = insert(:devbox_instance_session, instance: inst)
      child = insert(:devbox_instance_session, instance: inst, parent: thread, kind: :subagent)
      run = insert(:agent_run, user: inst.user, runner_type: :devbox, devbox_instance_id: inst.id, devbox_instance_session_id: thread.id)
      job = insert(:workbench_job, workbench: inst.workbench, user: inst.user)
      activity = insert(:workbench_job_activity, workbench_job: job)
      Repo.insert!(%Console.Schema.WorkbenchJobActivityAgentRun{workbench_job_activity_id: activity.id, agent_run_id: run.id})
      attrs = %{title: "Change", repository: run.repository, base_branch: "main", head_branch: "devbox/run-#{run.id}"}
      url = "https://github.com/pluralsh/console/pull/42"
      ingest = Console.Devboxes.Ingest
      assert {:ok, %{created: true, pull_request: observed}} = ingest.report_observed_pull_request(%{
        instance_id: inst.id, url: url, head_branch: attrs.head_branch
      }, inst.devbox.cluster)
      assert {:error, _} = ingest.devbox_pull_request(%{attrs | head_branch: "main"}, inst.id, child.id, inst.devbox.cluster)
      assert {:error, _} = ingest.devbox_pull_request(attrs, inst.id, nil, inst.devbox.cluster)
      expect(Console.Deployments.Pr.Dispatcher, :pr, fn _, _, _, _, _, _, _ -> {:ok, %{url: url, title: "Change"}} end)
      assert {:ok, pr} = ingest.devbox_pull_request(attrs, inst.id, child.id, inst.devbox.cluster)
      assert pr.id == observed.id
      assert pr.source == :mcp
      assert pr.agent_run_id == run.id
      assert pr.workbench_job_id == job.id
      assert pr.devbox_instance_session_id == thread.id
      assert refetch(run).head_branch == attrs.head_branch
    end

    test "someone with access starts a job for a checkout of a live instance" do
      inst = readable_instance()
      expect(PullRequests, :spawn_job, fn fun when is_function(fun, 0) -> {:ok, self()} end)

      {:ok, %Job{status: :running, repository: "console"} = job} = PullRequests.create(inst.id, %{repository: "console"}, inst.user)

      assert job.instance_id == inst.id
      assert_receive {:event, %PubSub.DevboxPullRequestJobUpdated{item: %Job{status: :running}}}
    end

    test "others can't, and the instance must be live" do
      inst = insert(:devbox_instance)
      {:error, _} = PullRequests.create(inst.id, %{repository: "console"}, insert(:user))

      ended = readable_instance(status: :completed)
      {:error, _} = PullRequests.create(ended.id, %{repository: "console"}, ended.user)
    end

    test "a thread must belong to the instance" do
      inst = readable_instance()
      other = insert(:devbox_instance_session)
      {:error, _} = PullRequests.create(inst.id, %{repository: "console", thread_id: other.id}, inst.user)
    end
  end

  describe "#run/3" do
    test "the box prepares the branch with the proxy's tool model, then console opens the pr" do
      insert(:scm_connection, default: true)
      inst = insert(:devbox_instance)
      thread = insert(:devbox_instance_session, instance: inst)
      expect(ProxyModels, :writer_model, fn -> "anthropic/claude-sonnet-5-5" end)
      expect(Control.Test, :prepare_pull_request, fn %{id: id}, %{repository: "console", model: "anthropic/claude-sonnet-5-5", thread_id: tid} ->
        assert id == inst.id
        assert tid == thread.id
        {:ok, @prepared}
      end)
      expect(Console.Deployments.Pr.Dispatcher, :pr, fn conn, "Add a health check", "Adds health().", "https://github.com/pluralsh/console.git", "main", "devbox/add-health", _ ->
        assert conn.commit_shas == %{"devbox/add-health" => "head-sha", "main" => "base-sha"}
        {:ok, %{url: "https://github.com/pluralsh/console/pull/7", title: "Add a health check"}}
      end)

      job = %Job{id: "j", instance_id: inst.id, repository: "console", status: :running}
      {:ok, %Job{status: :succeeded, url: "https://github.com/pluralsh/console/pull/7", writer: "ai_proxy"}} = PullRequests.run(job, inst, thread)

      [pr] = Console.Repo.all(Console.Schema.PullRequest)
      assert pr.source == :devbox
      assert pr.devbox_instance_id == inst.id
      assert pr.devbox_instance_session_id == thread.id
      assert_receive {:event, %PubSub.DevboxPullRequestJobUpdated{item: %Job{status: :succeeded}}}
    end

    test "failures from the box end the job with the reason" do
      inst = insert(:devbox_instance)
      expect(ProxyModels, :writer_model, fn -> nil end)
      expect(Control.Test, :prepare_pull_request, fn _, _ -> {:error, "console has no changes to open a pull request for"} end)

      job = %Job{id: "j", instance_id: inst.id, repository: "console", status: :running}
      {:ok, %Job{status: :failed, error: "console has no changes" <> _}} = PullRequests.run(job, inst, nil)
    end
  end

  describe "#writer/2" do
    test "console ai wins, else a subscription agent's cli, else the template" do
      inst = insert(:devbox_instance, agent: :claude, agent_billing: %{"codex" => "subscription"})
      thread = insert(:devbox_instance_session, instance: inst, agent: :codex)

      expect(ProxyModels, :writer_model, fn -> "openai/gpt-5.6-terra" end)
      assert PullRequests.writer(inst, thread) == %{model: "openai/gpt-5.6-terra"}

      stub(ProxyModels, :writer_model, fn -> nil end)
      assert PullRequests.writer(inst, thread) == %{agent: :codex}
      assert PullRequests.writer(inst, nil) == %{agent: :codex}

      proxied = insert(:devbox_instance, agent_billing: %{"claude" => "proxy"})
      assert PullRequests.writer(proxied, nil) == %{agent: nil}
    end
  end

  describe "#pr_review/1" do
    test "it comments with links to the instance and the session that opened the pr" do
      insert(:scm_connection, default: true)
      inst = insert(:devbox_instance)
      thread = insert(:devbox_instance_session, instance: inst, title: "Fix the | health check")
      pr = insert(:pull_request,
        url: "https://github.com/pluralsh/console/pull/1",
        devbox_instance: inst,
        devbox_instance_session: thread,
        metadata: %{"position" => 12}
      )

      expect(Console.Deployments.Pr.Dispatcher, :review, fn _, %{id: id}, body ->
        assert id == pr.id
        assert body =~ inst.devbox.name
        assert body =~ "[Fix the \\| health check](#{Console.url("/workbenches/#{inst.workbench_id}/devboxes/instances/#{inst.id}?position=12&thread=#{thread.id}")})"
        assert body =~ "[#{inst.name}](#{Console.url("/workbenches/#{inst.workbench_id}/devboxes/instances/#{inst.id}")})"
        {:ok, "comment-id"}
      end)

      {:ok, "comment-id"} = PullRequests.pr_review(pr)
    end

    test "without a session it links the instance alone" do
      insert(:scm_connection, default: true)
      inst = insert(:devbox_instance)
      pr = insert(:pull_request, url: "https://github.com/pluralsh/console/pull/2", devbox_instance: inst)

      expect(Console.Deployments.Pr.Dispatcher, :review, fn _, _, body ->
        refute body =~ "Session"
        assert body =~ "Open the instance"
        {:ok, "comment-id"}
      end)

      {:ok, _} = PullRequests.pr_review(pr)
    end
  end

  defp readable_instance(attrs \\ []) do
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    insert(:devbox_instance, Keyword.merge(attrs, user: user, workbench: wb))
    |> Console.Repo.preload([:user])
  end
end
