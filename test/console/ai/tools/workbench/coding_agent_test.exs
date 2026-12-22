defmodule Console.AI.Tools.Workbench.CodingAgentTest do
  use Console.DataCase, async: true

  alias Console.AI.Tool
  alias Console.AI.Workbench.Activity
  alias Console.AI.Tools.Workbench.CodingAgent
  alias Console.Deployments.{Agents, Workbenches}
  alias Console.Schema.{AgentPrompt, AgentRun, Workbench, WorkbenchJob, WorkbenchJobActivity}

  describe "changeset/2" do
    test "only exposes review mode when enabled for the job" do
      disabled = %CodingAgent{job: %WorkbenchJob{}}
      assert get_in(CodingAgent.json_schema(disabled), ["properties", "mode", "enum"]) == ~w(analyze write)
      refute get_in(CodingAgent.json_schema(disabled), ["properties", "mode", "description"]) =~ "review"
      refute CodingAgent.description(disabled) =~ "review"

      enabled = %CodingAgent{
        job: %WorkbenchJob{
          modes: %WorkbenchJob.Modes{
            coding: %WorkbenchJob.Modes.Coding{review: true}
          }
        }
      }
      schema = CodingAgent.json_schema(enabled)
      assert get_in(schema, ["properties", "mode", "enum"]) == ~w(analyze write review)
      assert get_in(schema, ["properties", "mode", "description"]) =~ "Review mode is enabled"
      assert get_in(schema, ["properties", "base_branch", "description"]) =~ "head branch"
      assert get_in(schema, ["properties", "pr_url", "description"]) =~ "Required for review mode"
      assert CodingAgent.description(enabled) =~ "Review mode is enabled for this job"
      assert CodingAgent.description(enabled) =~ "mode=review"
    end

    test "only exposes and accepts attachments when the workbench filesystem is enabled" do
      Mimic.stub(Console.PseudoFS, :enabled?, fn -> false end)
      tool = %CodingAgent{workbench: %Workbench{}, job: %WorkbenchJob{}}
      refute get_in(CodingAgent.json_schema(tool), ["properties", "attachments"])
      refute get_in(CodingAgent.json_schema(nil), ["properties", "attachments"])

      attrs = %{
        "mode" => "write",
        "repository" => "https://github.com/pluralsh/console.git",
        "prompt" => "fix it",
        "attachments" => ["/workbench/error.png"]
      }

      {:error, cs} = tool |> CodingAgent.changeset(attrs) |> Ecto.Changeset.apply_action(:update)
      assert "file attachments require the workbench filesystem to be enabled" in errors_on(cs).attachments
      {:ok, _} = tool |> CodingAgent.changeset(Map.delete(attrs, "attachments")) |> Ecto.Changeset.apply_action(:update)

      Mimic.stub(Console.PseudoFS, :enabled?, fn -> true end)
      assert get_in(CodingAgent.json_schema(tool), ["properties", "attachments", "type"]) == "array"
      {:ok, %CodingAgent{attachments: ["/workbench/error.png"]}} =
        tool |> CodingAgent.changeset(attrs) |> Ecto.Changeset.apply_action(:update)
    end

    test "review mode must be enabled and requires a branch" do
      attrs = %{
        "mode" => "review",
        "repository" => "https://github.com/pluralsh/console.git",
        "prompt" => "review https://github.com/pluralsh/console/pull/1"
      }

      {:error, disabled} =
        %CodingAgent{workbench: %Workbench{}, job: %WorkbenchJob{}}
        |> CodingAgent.changeset(attrs)
        |> Ecto.Changeset.apply_action(:update)

      assert "review mode is not enabled for this workbench job" in errors_on(disabled).mode

      job = %WorkbenchJob{
        modes: %WorkbenchJob.Modes{
          coding: %WorkbenchJob.Modes.Coding{review: true}
        }
      }

      {:error, missing_branch} =
        %CodingAgent{workbench: %Workbench{}, job: job}
        |> CodingAgent.changeset(attrs)
        |> Ecto.Changeset.apply_action(:update)

      assert "can't be blank" in errors_on(missing_branch).base_branch
      assert "can't be blank" in errors_on(missing_branch).pr_url

      assert {:ok, %CodingAgent{mode: :review, base_branch: "agent/review", pr_url: pr_url}} =
               %CodingAgent{workbench: %Workbench{}, job: job}
               |> CodingAgent.changeset(
                 attrs
                 |> Map.put("base_branch", "agent/review")
                 |> Map.put("pr_url", "https://github.com/pluralsh/console/pull/1")
               )
               |> Ecto.Changeset.apply_action(:update)

      assert pr_url == "https://github.com/pluralsh/console/pull/1"
    end

    test "review mode rejects a run_id" do
      job = %WorkbenchJob{
        modes: %WorkbenchJob.Modes{
          coding: %WorkbenchJob.Modes.Coding{review: true}
        }
      }

      {:error, changeset} =
        %CodingAgent{workbench: %Workbench{}, job: job}
        |> CodingAgent.changeset(%{
          "mode" => "review",
          "repository" => "https://github.com/pluralsh/console.git",
          "prompt" => "review the pull request",
          "run_id" => Ecto.UUID.generate(),
          "base_branch" => "agent/review",
          "pr_url" => "https://github.com/pluralsh/console/pull/1"
        })
        |> Ecto.Changeset.apply_action(:update)

      assert "review mode cannot continue a prior run" in errors_on(changeset).run_id
    end

    test "job babysit mode forces babysitting on" do
      job = %WorkbenchJob{
        modes: %WorkbenchJob.Modes{
          coding: %WorkbenchJob.Modes.Coding{babysit: true}
        }
      }

      assert {:ok, %CodingAgent{babysit: true}} =
               %CodingAgent{workbench: %Workbench{}, job: job}
               |> CodingAgent.changeset(%{
                 "mode" => "write",
                 "repository" => "https://github.com/pluralsh/console.git",
                 "prompt" => "update the readme",
                 "babysit" => false
               })
               |> Ecto.Changeset.apply_action(:update)
    end

    test "job approval mode forces approval on" do
      job = %WorkbenchJob{
        modes: %WorkbenchJob.Modes{
          coding: %WorkbenchJob.Modes.Coding{approval: true}
        }
      }

      assert {:ok, %CodingAgent{approval: true}} =
               %CodingAgent{workbench: %Workbench{}, job: job}
               |> CodingAgent.changeset(%{
                 "mode" => "write",
                 "repository" => "https://github.com/pluralsh/console.git",
                 "prompt" => "update the readme",
                 "approval" => false
               })
               |> Ecto.Changeset.apply_action(:update)
    end

    test "rejects legacy continuation arguments even when supplied on their own" do
      tool = %CodingAgent{workbench: %Workbench{}, job: %WorkbenchJob{}}
      attrs = %{"mode" => "write", "repository" => "https://github.com/pluralsh/console.git", "prompt" => "fix it"}

      for {field, value} <- [{"followup", true}, {"head_branch", "agent/old"}] do
        refute Map.has_key?(CodingAgent.json_schema(tool)["properties"], field)
        assert {:error, cs} = Tool.validate(tool, Map.put(attrs, field, value))
        assert Enum.any?(errors_on(cs).run_id, &String.contains?(&1, "Use run_id"))
      end
      assert {:error, cs} = Tool.validate(tool, %{"prompt" => "start fresh"})
      assert errors_on(cs).mode && errors_on(cs).repository
    end

    test "job plan mode requires analyze mode" do
      job = %WorkbenchJob{modes: %WorkbenchJob.Modes{plan: true}}

      {:error, changeset} =
        %CodingAgent{workbench: %Workbench{}, job: job}
        |> CodingAgent.changeset(%{
          "mode" => "write",
          "repository" => "https://github.com/pluralsh/console.git",
          "prompt" => "investigate the issue"
        })
        |> Ecto.Changeset.apply_action(:update)

      assert "write mode is not allowed for workbench jobs that specify planning mode" in errors_on(changeset).mode

      assert {:ok, %CodingAgent{mode: :analyze}} =
               %CodingAgent{workbench: %Workbench{}, job: job}
               |> CodingAgent.changeset(%{
                 "mode" => "analyze",
                 "repository" => "https://github.com/pluralsh/console.git",
                 "prompt" => "investigate the issue"
               })
               |> Ecto.Changeset.apply_action(:update)
    end
  end

  describe "orchestrator coding prompt" do
    test "explains review only when enabled" do
      enabled = job_prompt(review: true)
      assert enabled =~ "`review`: review an existing pull request"
      assert enabled =~ "mode=review"
      assert enabled =~ "**head** branch"

      disabled = job_prompt(review: false)
      refute disabled =~ "`review`: review an existing pull request"
      refute disabled =~ "mode=review"
    end

    test "only explains attachments when the workbench filesystem is enabled" do
      assert job_prompt(filesystem: true) =~ "`attachments` param"
      refute job_prompt(filesystem: false) =~ "`attachments` param"
    end

    test "only explains running the coding agent when it's available" do
      assert job_prompt(coding: true) =~ "### Running the coding agent"
      refute job_prompt(coding: false) =~ "### Running the coding agent"
    end
  end

  defp job_prompt(assigns) do
    assigns = Keyword.merge([
      job: %WorkbenchJob{result: nil},
      engine: %{iteration: 0, max_iterations: 50},
      actions: %{functions: false, kubernetes: false},
      coding: true,
      review: false,
      self_service: false,
      filesystem: false
    ], assigns)

    EEx.eval_file(Console.priv_filename(["prompts", "workbench", "job.md.eex"]), assigns: assigns)
  end

  describe "continuing a prior coding run" do
    setup do
      user = insert(:user)
      job = insert(:workbench_job, user: user)
      Tool.context(user: user)
      Mimic.stub(Console, :conf, fn
        :object_store -> true
        key -> Mimic.call_original(Console, :conf, [key])
      end)
      tool = %CodingAgent{workbench: job.workbench, job: job}
      {:ok, job: job, user: user, tool: tool}
    end

    test "run_id requeues the same run with a new activity and prompt attachments", c do
      run = prior_run(c.job, c.user)
      insert(:agent_run_upload, agent_run: run)
      Mimic.stub(Console.PseudoFS, :enabled?, fn -> true end)
      wid = c.job.workbench_id
      Mimic.expect(Console.PseudoFS, :stat, fn ^wid, "/notes.txt" ->
        {:ok, %Pseudofs.V1.StatResponse{kind: :FILE, size: 7}}
      end)

      {:ok, args} = Tool.validate(c.tool, %{"run_id" => run.id, "prompt" => "read the notes", "attachments" => ["/workbench/notes.txt"]})
      assert {:ok, updated} = CodingAgent.implement(args)
      assert updated.id == run.id
      assert updated.status == :pending
      assert updated.followup
      assert Repo.aggregate(AgentRun, :count) == 1
      assert %{type: :coding, status: :running, prompt: "read the notes", agent_run_id: id} = updated.activity
      assert id == run.id
      assert length(Repo.all(WorkbenchJobActivity.for_agent_run(id))) == 2

      prompt = Repo.get_by!(AgentPrompt, agent_run_id: id) |> Repo.preload(:attachments)
      assert prompt.prompt =~ "read the notes"
      assert prompt.prompt =~ "MUST call updateAgentRunAnalysis again"
      assert [%{path: "/notes.txt", workbench_id: ^wid}] = prompt.attachments
    end

    test "pr_url selects the latest matching run owned by the actor on the workbench", c do
      old = prior_run(c.job, c.user, inserted_at: Timex.shift(Timex.now(), minutes: -1))
      pr = insert(:pull_request, agent_run: old)
      job = insert(:workbench_job, workbench: c.job.workbench, user: c.user)
      latest = prior_run(job, c.user, followup_pr_url: pr.url)
      insert(:agent_run_upload, agent_run: latest)
      prior_run(c.job, insert(:user), followup_pr_url: pr.url)
      prior_run(insert(:workbench_job), c.user, followup_pr_url: pr.url)

      {:ok, args} = Tool.validate(c.tool, %{"pr_url" => pr.url, "prompt" => "revise it"})
      assert {:ok, updated} = CodingAgent.implement(args)
      assert updated.id == latest.id
      assert Repo.preload(updated, :workbench_job).workbench_job.id == c.job.id
      assert refetch(old).status == :successful

      {:ok, _} = update_record(updated, %{status: :running})
      {:ok, _} = Workbenches.cancel_job_subagents(job)
      assert refetch(updated).status == :running
    end

    test "a newer review does not shadow the run that created the PR", c do
      run = prior_run(c.job, c.user, inserted_at: Timex.shift(Timex.now(), minutes: -1))
      pr = insert(:pull_request, agent_run: run)
      insert(:agent_run_upload, agent_run: run)
      prior_run(c.job, c.user, mode: :review, followup_pr_url: pr.url)
      assert {:ok, updated} = CodingAgent.implement(%{c.tool | pr_url: pr.url, prompt: "revise it"})
      assert updated.id == run.id
    end

    test "run_id queues a live analyze turn and ignores the previous result and late completion", c do
      cluster = insert(:cluster)
      run = prior_run(c.job, c.user, mode: :analyze, status: :running, runtime: insert(:agent_runtime, cluster: cluster),
        analysis: %{summary: "previous", analysis: "old details"}, pod_reference: %{name: "agent", namespace: "ns"})
      assert {:ok, _} = Agents.create_prompt("earlier prompt", run.id, c.user)
      args = %{c.tool | run_id: run.id, prompt: "explain the test"}
      assert {:ok, updated} = CodingAgent.implement(args)
      assert updated.id == run.id
      assert updated.pod_reference == run.pod_reference
      assert %{status: :running, analysis: nil, followup: false, activity: %{status: :running}} = updated
      assert [earlier, prompt] = AgentPrompt.for_run(run.id) |> AgentPrompt.ordered() |> Repo.all()
      assert updated.pending_prompt_id == prompt.id
      assert prompt.prompt =~ "explain the test"
      assert prompt.prompt =~ "updateAgentRunAnalysis"
      assert_receive {:event, %Console.PubSub.AgentPromptCreated{item: %{id: id}}} when id == prompt.id

      assert {:ok, _} = Agents.update_agent_run(%{status: :running, prompt_id: earlier.id}, run.id, cluster)
      assert {:ok, _} = Agents.update_analysis(%{summary: "unrelated", analysis: "earlier answer"}, run.id, c.user)
      assert {:ok, %{status: :running}} = Agents.update_agent_run(%{status: :successful}, run.id, cluster)
      assert {:timeout, _} = Activity.await_run(run, 10)
      assert {:ok, %{pending_prompt_id: nil, analysis: nil}} =
        Agents.update_agent_run(%{status: :running, prompt_id: prompt.id}, run.id, cluster)
      assert {:timeout, _} = Activity.await_run(run, 10)
      assert {:ok, _} = Agents.update_analysis(%{summary: "fresh", analysis: "new details"}, run.id, c.user)
      assert {:ok, _} = Agents.update_agent_run(%{status: :running, prompt_id: prompt.id}, run.id, cluster)
      assert {:success, %{analysis: %{summary: "fresh"}}} = Activity.await_run(run, 100)
      assert {:error, "Workbench is still collecting" <> _} = CodingAgent.implement(args)
      assert {:ok, %{status: :successful}} = Agents.update_agent_run(%{status: :successful}, run.id, cluster)
      assert Repo.aggregate(WorkbenchJobActivity.for_agent_run(run.id), :count) == 2
    end

    test "pr_url continues a babysitting write session without restarting or deleting queued prompts", c do
      cluster = insert(:cluster)
      run = prior_run(c.job, c.user, mode: :write, status: :babysitting, babysit: true,
        runtime: insert(:agent_runtime, cluster: cluster), analysis: %{summary: "first", analysis: "previous change"})
      pr = insert(:pull_request, agent_run: run)
      assert {:ok, _} = Agents.create_prompt("existing prompt", run.id, c.user)
      assert {:ok, updated} = CodingAgent.implement(%{c.tool | pr_url: pr.url, prompt: "fix the typo"})
      assert updated.id == run.id
      assert %{status: :running, analysis: nil, followup: false, babysit: true} = updated
      assert [%{prompt: "existing prompt"}, next] = AgentPrompt.for_run(run.id) |> AgentPrompt.ordered() |> Repo.all()
      assert next.prompt =~ "fix the typo"
      assert {:ok, %{status: :running}} = Agents.update_agent_run(%{status: :babysitting}, run.id, cluster)
      assert {:ok, _} = Agents.update_agent_run(%{status: :running, prompt_id: next.id}, run.id, cluster)
      assert {:timeout, _} = Activity.await_run(run, 10)
      assert {:ok, _} = Agents.update_analysis(%{summary: "fixed", analysis: "corrected typo"}, run.id, c.user)
      assert {:ok, %{status: :babysitting}} = Agents.update_agent_run(%{status: :babysitting}, run.id, cluster)
      assert {:success, %{analysis: %{summary: "fixed"}}} = Activity.await_run(run, 100)
    end

    test "live write continuations reject incompatible babysitting policies before adding a turn", c do
      run = prior_run(c.job, c.user, mode: :write, status: :babysitting, babysit: true,
        analysis: %{summary: "previous", analysis: "old details"})
      pr = insert(:pull_request, agent_run: run)
      tool = %{c.tool | workbench: %Workbench{}}
      for selector <- [%{"pr_url" => pr.url}, %{"run_id" => run.id}] do
        {:ok, args} = Tool.validate(tool, Map.merge(selector, %{"prompt" => "fix the typo", "babysit" => true}))
        assert args.babysit == false
        assert {:error, "a live coding run cannot change its babysitting setting" <> _} = CodingAgent.implement(args)
        assert %{status: :babysitting, babysit: true, analysis: %{summary: "previous"}} = refetch(run)
        refute Repo.exists?(AgentPrompt.for_run(run.id))
        assert Repo.aggregate(WorkbenchJobActivity.for_agent_run(run.id), :count) == 1
      end
      refute_new_activity_events(c.job.id, "fix the typo")
    end

    test "an ordinary mid-run prompt does not intercept the harness's completion", c do
      cluster = insert(:cluster)
      run = insert(:agent_run, user: c.user, runtime: insert(:agent_runtime, cluster: cluster))
      activity = insert(:workbench_job_activity, type: :coding, workbench_job: c.job)
      assert {:ok, _} = Workbenches.associate_agent_run(activity, run.id)
      assert {:ok, _} = Agents.create_prompt("extra context", run.id, c.user)
      assert {:ok, %{status: :successful}} = Agents.update_agent_run(%{status: :successful}, run.id, cluster)
    end

    test "a terminal run retains its result until Workbench finishes the activity", c do
      run = prior_run(c.job, c.user, babysit: true)
      insert(:agent_run_upload, agent_run: run)
      args = %{c.tool | run_id: run.id, prompt: "continue"}
      assert {:ok, turn} = CodingAgent.implement(args)
      analysis = %{summary: "first", analysis: "details"}
      {:ok, _} = update_record(turn, %{status: :successful, analysis: analysis})

      assert {:error, "Workbench is still collecting" <> _} = CodingAgent.implement(args)
      assert {:error, "Workbench is still collecting" <> _} = Agents.create_prompt("next", run.id, c.user)
      assert refetch(run).analysis.summary == "first"
      assert length(Repo.all(WorkbenchJobActivity.for_agent_run(run.id))) == 2

      {:ok, _} = Workbenches.update_job_activity(%{status: :successful, result: %{output: "details"}}, turn.activity)
      assert {:ok, _} = Agents.create_prompt("next", run.id, c.user)
      assert %{analysis: nil, babysit: true} = refetch(run)
    end

    test "continuations apply the current job's forced and disabled babysitting settings", c do
      for enabled <- [true, false] do
        run = prior_run(c.job, c.user, babysit: not enabled)
        insert(:agent_run_upload, agent_run: run)
        modes = %WorkbenchJob.Modes{coding: %WorkbenchJob.Modes.Coding{babysit: enabled}}
        tool = %{c.tool | job: %{c.job | modes: modes}, workbench: %Workbench{}}
        {:ok, args} = Tool.validate(tool, %{"run_id" => run.id, "prompt" => "continue", "babysit" => not enabled})
        assert {:ok, _} = CodingAgent.implement(args)
        assert refetch(run).babysit == enabled
      end
    end

    test "a failed file link rolls back the continuation and its activity", c do
      run = prior_run(c.job, c.user)
      insert(:agent_run_upload, agent_run: run)
      Mimic.stub(Console.PseudoFS, :enabled?, fn -> true end)
      args = %{c.tool | run_id: run.id, prompt: "read the file", attachments: ["/outside/workbench"]}
      assert {:error, _} = CodingAgent.implement(args)
      assert refetch(run).status == :successful
      refute Repo.get_by(AgentPrompt, agent_run_id: run.id)
      assert [%{status: :successful}] = Repo.all(WorkbenchJobActivity.for_workbench_job(c.job.id))
      refute_new_activity_events(c.job.id, args.prompt)
    end

    test "competing continuations create only one new activity and queued prompt", c do
      box = insert(:devbox_instance, user: c.user, status: :suspended)
      thread = insert(:devbox_instance_session, instance: box, user: c.user)
      run = prior_run(c.job, c.user, runner_type: :devbox, devbox_instance: box, devbox_instance_session: thread)

      tasks = for text <- ~w(alpha beta) do
        Task.async(fn ->
          Tool.context(user: c.user)
          CodingAgent.implement(%{c.tool | run_id: run.id, prompt: text})
        end)
      end

      {accepted, rejected} = Task.await_many(tasks) |> Enum.split_with(&match?({:ok, _}, &1))
      assert [{:ok, %{activity: %{prompt: prompt}}}] = accepted
      assert [{:error, "the prior coding run has not finished" <> _}] = rejected
      assert [queued] = Repo.all(AgentPrompt.for_run(run.id))
      assert String.starts_with?(queued.prompt, prompt)
      assert Repo.aggregate(WorkbenchJobActivity.for_workbench_job(c.job.id), :count) == 2
    end

    test "another owner or workbench cannot use the run ID or PR URL", c do
      for run <- [prior_run(c.job, insert(:user)), prior_run(insert(:workbench_job), c.user)] do
        pr = insert(:pull_request, agent_run: run)
        assert {:error, "no matching prior run" <> _} = CodingAgent.implement(%{c.tool | run_id: run.id, prompt: "continue"})
        assert {:error, "no matching prior run" <> _} = CodingAgent.implement(%{c.tool | pr_url: pr.url, prompt: "continue"})
        refute Repo.get_by(AgentPrompt, agent_run_id: run.id)
      end
    end

    test "rejects unfinished, review and non-resumable runs", c do
      for {attrs, message} <- [
        {[status: :running], "has not finished"},
        {[mode: :analyze, status: :running], "has not finished"},
        {[mode: :write, status: :pending_approval], "has not finished"},
        {[mode: :review, status: :babysitting], "review mode"},
        {[mode: :review], "review mode"},
        {[], "Start a new coding run"},
        {[runner_type: :devbox], "Start a new coding run"}
      ] do
        run = prior_run(c.job, c.user, attrs)
        assert {:error, reason} = CodingAgent.implement(%{c.tool | run_id: run.id, prompt: "continue"})
        assert reason =~ message
        refute Repo.get_by(AgentPrompt, agent_run_id: run.id)
      end
    end
  end

  defp refute_new_activity_events(job_id, prompt) do
    refute_receive {:event, %Console.PubSub.WorkbenchJobActivityCreated{item: %{workbench_job_id: ^job_id}}}
    refute_receive {:event, %Console.PubSub.WorkbenchJobActivityUpdated{item: %{workbench_job_id: ^job_id, prompt: ^prompt}}}
  end

  defp prior_run(job, user, attrs \\ []) do
    run = insert(:agent_run, Keyword.merge([user: user, status: :successful], attrs))
    activity = insert(:workbench_job_activity, type: :coding, workbench_job: job)
    {:ok, activity} = Workbenches.associate_agent_run(activity, run.id)
    {:ok, _} = Workbenches.update_job_activity(%{status: :successful, result: %{output: "original result"}}, activity)
    run
  end

  describe "implement/1" do
    test "creates a review run on the requested branch" do
      user = insert(:user)
      runtime = insert(:agent_runtime, create_bindings: [%{user_id: user.id}])
      Tool.context(user: user, runtime: runtime)

      assert {:ok, %AgentRun{id: run_id, mode: :review, branch: "agent/review", followup_pr_url: pr_url}} =
               CodingAgent.implement(%CodingAgent{
                 mode: :review,
                 repository: "https://github.com/pluralsh/console.git",
                 prompt: "review https://github.com/pluralsh/console/pull/1",
                 base_branch: "agent/review",
                 pr_url: "https://github.com/pluralsh/console/pull/1",
                 approval: false
               })

      assert pr_url == "https://github.com/pluralsh/console/pull/1"
      assert %AgentRun{mode: :review, branch: "agent/review", followup_pr_url: ^pr_url} = Repo.get!(AgentRun, run_id)
    end

    test "creates a coding activity for the run when spawned by a workbench job" do
      user = insert(:user)
      runtime = insert(:agent_runtime, create_bindings: [%{user_id: user.id}])
      job = insert(:workbench_job)
      Tool.context(user: user, runtime: runtime)

      {:ok, %AgentRun{id: run_id, tool: %Tool{id: "call-1"}}} =
        CodingAgent.implement(%CodingAgent{
          id: %Tool{id: "call-1", name: "workbench_coding_agent", arguments: %{"prompt" => "update the readme"}},
          job: job,
          mode: :write,
          repository: "https://github.com/pluralsh/console.git",
          prompt: "update the readme",
          approval: false
        })

      [activity] = Repo.all(WorkbenchJobActivity.for_workbench_job(job.id))
      assert activity.type == :coding
      assert activity.status == :running
      assert activity.prompt == "update the readme"
      assert activity.agent_run_id == run_id
      assert activity.tool_call.call_id == "call-1"
      assert activity.tool_call.name == "workbench_coding_agent"

      %AgentRun{workbench_job: %{id: job_id}} = Repo.preload(Repo.get!(AgentRun, run_id), :workbench_job)
      assert job_id == job.id
    end

    test "fails the coding activity if the run can't be created" do
      user = insert(:user)
      runtime = insert(:agent_runtime)
      job = insert(:workbench_job)
      Tool.context(user: user, runtime: runtime)

      {:error, _} =
        CodingAgent.implement(%CodingAgent{
          id: %Tool{id: "call-1", name: "workbench_coding_agent", arguments: %{}},
          job: job,
          mode: :write,
          repository: "https://github.com/pluralsh/console.git",
          prompt: "update the readme",
          approval: false
        })

      [activity] = Repo.all(WorkbenchJobActivity.for_workbench_job(job.id))
      assert activity.status == :failed
      assert activity.result.error =~ "failed to create agent run"
      refute activity.agent_run_id
    end

    test "links workbench files passed as attachments to the agent run" do
      user = insert(:user)
      runtime = insert(:agent_runtime, create_bindings: [%{user_id: user.id}])
      activity = insert(:workbench_job_activity)
      Tool.context(user: user, runtime: runtime)
      Mimic.expect(Console.PseudoFS, :enabled?, fn -> true end)
      Mimic.expect(Console.PseudoFS, :stat, fn _, "/_plrl_/uploads/1/error.png" ->
        {:ok, %Pseudofs.V1.StatResponse{kind: :FILE, size: 7}}
      end)

      {:ok, %AgentRun{} = run} =
        CodingAgent.implement(%CodingAgent{
          mode: :write,
          repository: "https://github.com/pluralsh/console.git",
          prompt: "fix the error in the screenshot",
          approval: false,
          activity: activity,
          attachments: ["/workbench/_plrl_/uploads/1/error.png"]
        })

      %{attachments: [attachment]} = Repo.preload(run, :attachments)
      assert attachment.path == "/_plrl_/uploads/1/error.png"
      assert attachment.filetype == "image/png"
    end

    test "creates an agent run when base_branch is nil" do
      user = insert(:user)
      runtime = insert(:agent_runtime, create_bindings: [%{user_id: user.id}])
      Tool.context(user: user, runtime: runtime)

      assert {:ok, %AgentRun{id: run_id, branch: nil}} =
               CodingAgent.implement(%CodingAgent{
                 mode: :write,
                 repository: "https://github.com/pluralsh/console.git",
                 prompt: "update the readme",
                 base_branch: nil,
                 approval: false
               })

      run = Repo.get!(AgentRun, run_id)
      assert run.branch == nil
      assert run.prompt == "update the readme"
      assert run.repository == "https://github.com/pluralsh/console.git"
    end

    test "persists skills passed in the name to skill map form" do
      user = insert(:user)
      runtime = insert(:agent_runtime, create_bindings: [%{user_id: user.id}])
      Tool.context(user: user, runtime: runtime)

      assert {:ok, %AgentRun{id: run_id}} =
               CodingAgent.implement(%CodingAgent{
                 mode: :write,
                 repository: "https://github.com/pluralsh/console.git",
                 prompt: "update the readme",
                 approval: false,
                 skills: %{
                   "readme-helper" => %{
                     name: "readme-helper",
                     description: "Helps update README files",
                     contents: "Always keep examples runnable.",
                     subagents: [:coding]
                   }
                 }
               })

      run = Repo.get!(AgentRun, run_id)
      assert [%{name: "readme-helper", description: "Helps update README files", contents: "Always keep examples runnable."}] = run.skills
    end
  end
end
