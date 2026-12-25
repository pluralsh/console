defmodule Console.Devboxes.ThreadsTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes.{Control, Threads}
  alias Console.Schema.{DevboxInstanceSession, Devbox}

  describe "#create_thread/3" do
    test "it creates a thread and binds the agent's session id" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn %{id: id}, %DevboxInstanceSession{}, %{model: "opus", prompt: [%{"type" => "text", "text" => "hi"}], principal: %{user_id: uid}} ->
        assert id == inst.id
        assert uid == inst.user_id
        {:ok, %{session_id: "sess-abc"}}
      end)

      {:ok, thread} = Threads.create_thread(%{model: "opus", prompt: "hi", title: "my thread"}, inst.id, inst.user)

      assert thread.acp_session_id == "sess-abc"
      assert thread.status == :active
      assert thread.agent == :claude
      assert thread.cwd == "~"
      assert thread.user_id == inst.user_id
      assert DevboxInstanceSession.display_title(thread) == "my thread"
      assert_receive {:event, %Console.PubSub.DevboxThreadUpdated{item: %{id: id}}}
      assert id == thread.id
    end

    test "a thread the box starts in the background shows its first prompt queued until the box reports it" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, _, %{prompt: [%{"type" => "text", "text" => "hi"}], prompt_id: pid} ->
        send(self(), {:prompt_id, pid})
        {:ok, %{session_id: nil, background: true, prompt_accepted: true}}
      end)

      {:ok, thread} = Threads.create_thread(%{prompt: "hi"}, inst.id, inst.user)

      assert_receive {:prompt_id, pid}
      assert thread.status == :active
      refute thread.acp_session_id
      assert [%{prompt_id: ^pid, text: "hi"}] = thread.queued_prompts
    end

    test "a starting thread takes the box's row for it, so it reads as running until the box reports again" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, %{id: tid}, %{prompt_id: pid} ->
        {:ok, %{session_id: nil, background: true, prompt_accepted: true, row: %{
          thread_id: tid,
          status: :THREAD_STATUS_ACTIVE,
          revision: 1,
          foreground: %{state: :FOREGROUND_STATE_KIND_RUNNING},
          queued_prompts: [%{prompt_id: pid, content: [%{text: %{text: "hi"}}]}]
        }}}
      end)

      {:ok, thread} = Threads.create_thread(%{prompt: "hi"}, inst.id, inst.user)

      assert thread.foreground_state == :running
      assert thread.revision == 1
      assert [%{text: "hi"}] = thread.queued_prompts
      assert DevboxInstanceSession.stage(thread) == :running
    end

    test "a thread whose start failed reads as completed, its prompt still queued for a retry" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, %{id: tid}, %{prompt_id: pid} ->
        {:ok, %{session_id: nil, background: true, prompt_accepted: true, row: %{
          thread_id: tid,
          revision: 2,
          foreground: %{state: :FOREGROUND_STATE_KIND_IDLE, stop_reason: "error", error: %{message: "boom"}},
          queued_prompts: [%{prompt_id: pid, content: [%{text: %{text: "hi"}}]}]
        }}}
      end)

      {:ok, thread} = Threads.create_thread(%{prompt: "hi"}, inst.id, inst.user)

      assert thread.foreground_state == :idle
      assert %{"message" => "boom"} = Repo.get!(DevboxInstanceSession, thread.id).error
      assert [%{text: "hi"}] = thread.queued_prompts
      assert DevboxInstanceSession.stage(thread) == :completed
    end

    test "a report the box sent while answering wins over its older answer" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, %{id: tid}, _ ->
        # the index landed first, with the turn already over
        Repo.get!(DevboxInstanceSession, tid)
        |> DevboxInstanceSession.changeset(%{revision: 3, foreground_state: :idle, stop_reason: "end_turn"})
        |> Repo.update!()

        {:ok, %{session_id: nil, background: true, prompt_accepted: true,
                row: %{thread_id: tid, revision: 1, foreground: %{state: :FOREGROUND_STATE_KIND_RUNNING}}}}
      end)

      {:ok, thread} = Threads.create_thread(%{prompt: "hi"}, inst.id, inst.user)

      assert thread.revision == 3
      assert thread.foreground_state == :idle
      assert thread.stop_reason == "end_turn"
    end

    test "a thread waits for its session id if the agent hasn't returned one" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, _, _ -> {:ok, %{}} end)

      {:ok, %{status: :waiting}} = Threads.create_thread(%{}, inst.id, inst.user)
    end

    test "it validates the model and working directory" do
      inst = owned_instance()

      {:error, _} = Threads.create_thread(%{model: "haiku"}, inst.id, inst.user)
      {:error, _} = Threads.create_thread(%{cwd: "/etc"}, inst.id, inst.user)
    end

    test "it fails on ended instances" do
      inst = owned_instance(status: :cancelled)

      {:error, _} = Threads.create_thread(%{}, inst.id, inst.user)
    end

    test "it is gated on the workbench budget for proxy billed agents" do
      inst = owned_instance(workbench_attrs: [budget: %Console.Schema.Workbench.Budget{
        enabled: true,
        maximum: 100,
        min_free: 10,
        unit: :token,
        last: 0,
        last_updated: DateTime.utc_now()
      }])

      {:error, msg} = Threads.create_thread(%{}, inst.id, inst.user)
      assert msg =~ "budget"
    end

    test "it returns a typed error if the cluster is offline" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, _, _ -> {:error, :not_connected} end)

      {:error, %{extensions: %{code: "CLUSTER_OFFLINE"}}} = Threads.create_thread(%{}, inst.id, inst.user)

      [%{status: :deleted}] = Console.Repo.all(DevboxInstanceSession.for_instance(inst.id))
    end

    test "a thread ingest already attached survives a failed gateway call" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, thread, _ ->
        thread
        |> DevboxInstanceSession.changeset(%{acp_session_id: "sess-ingested"})
        |> Console.Repo.update!()
        {:error, :timeout}
      end)

      {:error, _} = Threads.create_thread(%{}, inst.id, inst.user)

      [%{status: :active, acp_session_id: "sess-ingested"}] = Console.Repo.all(DevboxInstanceSession.for_instance(inst.id))
    end

    test "a failed first prompt keeps the created session" do
      inst = owned_instance()
      expect(Control.Test, :create_thread, fn _, _, _ ->
        {:ok, %{session_id: "sess-abc", prompt_error: {:error, :not_connected}}}
      end)

      {:error, %{extensions: %{code: "CLUSTER_OFFLINE"}}} = Threads.create_thread(%{prompt: "hi"}, inst.id, inst.user)

      [%{status: :active, acp_session_id: "sess-abc"}] = Console.Repo.all(DevboxInstanceSession.for_instance(inst.id))
    end
  end

  describe "thread lifecycle" do
    test "threads can be closed, resumed, renamed and deleted" do
      thread = owned_thread()

      {:ok, closed} = Threads.close_thread(thread.id, thread.user)
      assert closed.status == :closed

      {:ok, resumed} = Threads.resume_thread(thread.id, thread.user)
      assert resumed.status == :active

      {:ok, renamed} = Threads.rename_thread(thread.id, "renamed", thread.user)
      assert renamed.user_title == "renamed"

      {:ok, deleted} = Threads.delete_thread(thread.id, thread.user)
      assert deleted.status == :deleted
    end

    test "unsupported lifecycle operations return a typed error" do
      thread = owned_thread(devbox_attrs: [agents: [%Devbox.Agent{type: :claude, default: true}]])

      {:error, %{extensions: %{code: "UNSUPPORTED"}}} = Threads.close_thread(thread.id, thread.user)
      {:error, %{extensions: %{code: "UNSUPPORTED"}}} = Threads.fork_thread(thread.id, %{}, thread.user)
    end

    test "deleting still works for agents without session/delete" do
      thread = owned_thread()
      expect(Control.Test, :delete_thread, fn _, _ -> {:error, :unsupported} end)

      {:ok, %{status: :deleted}} = Threads.delete_thread(thread.id, thread.user)
    end

    test "only the creator or workbench writers can delete a thread" do
      inst = owned_instance()
      thread = insert(:devbox_instance_session, instance: inst, user: insert(:user))

      {:error, _} = Threads.delete_thread(thread.id, inst.user)
      {:ok, _} = Threads.close_thread(thread.id, inst.user)
    end

    test "threads can be forked" do
      thread = owned_thread(acp_session_id: "sess-src")
      expect(Control.Test, :fork_thread, fn _, %{acp_session_id: "sess-src"}, %DevboxInstanceSession{} ->
        {:ok, %{session_id: "sess-fork"}}
      end)

      {:ok, fork} = Threads.fork_thread(thread.id, %{}, thread.user)

      assert fork.acp_session_id == "sess-fork"
      assert fork.id != thread.id
      assert fork.user_title =~ "Fork of"
    end
  end

  describe "#send_prompt/4" do
    test "it sends ACP content blocks" do
      thread = owned_thread()
      expect(Control.Test, :send_prompt, fn _, %{id: id}, [%{"type" => "text", "text" => "do it"}], [], _ ->
        assert id == thread.id
        :ok
      end)

      {:ok, _} = Threads.send_prompt(thread.id, "do it", thread.user)
    end

    test "a prompt the box queues is on the thread's queue at once" do
      thread = owned_thread()
      expect(Control.Test, :send_prompt, fn _, _, _, _, _ ->
        {:ok, %{prompt_id: "p-1", disposition: :PROMPT_DISPOSITION_QUEUED, message_id: "prompt-p-1"}}
      end)

      {:ok, updated} = Threads.send_prompt(thread.id, "after this", thread.user)
      assert [%{prompt_id: "p-1", text: "after this"}] = updated.queued_prompts
      assert [%{prompt_id: "p-1"}] = refetch(thread).queued_prompts
    end

    test "a prompt the box sends right away isn't queued" do
      thread = owned_thread()
      expect(Control.Test, :send_prompt, fn _, _, _, _, _ ->
        {:ok, %{prompt_id: "p-2", disposition: :PROMPT_DISPOSITION_SENT, message_id: "prompt-p-2"}}
      end)

      {:ok, updated} = Threads.send_prompt(thread.id, "now", thread.user)
      assert updated.queued_prompts in [nil, []]
    end

    @tag :tmp_dir
    test "it sends attachments, and a prompt can be attachments alone", %{tmp_dir: dir} do
      thread = owned_thread()
      path = Path.join(dir, "notes.md")
      File.write!(path, "# notes")
      expect(Control.Test, :send_prompt, fn _, _, [], [%{name: "notes.md", mime_type: "text/markdown", data: "# notes"}], _ -> :ok end)

      {:ok, _} = Threads.send_prompt(thread.id, "", thread.user, [%Plug.Upload{path: path, filename: "notes.md"}])
    end

    @tag :tmp_dir
    test "it enforces attachment limits", %{tmp_dir: dir} do
      thread = owned_thread()
      path = Path.join(dir, "f.txt")
      File.write!(path, "x")
      upload = %Plug.Upload{path: path, filename: "f.txt"}
      big = Path.join(dir, "big.bin")
      File.write!(big, :binary.copy("x", 24 * 1024 * 1024 + 1))

      {:error, "a prompt can have at most 10" <> _} = Threads.send_prompt(thread.id, "hi", thread.user, List.duplicate(upload, 11))
      {:error, "attachments can total at most 24 MB" <> _} = Threads.send_prompt(thread.id, "hi", thread.user, [%Plug.Upload{path: big, filename: "big.bin"}])
      {:error, "a prompt needs text or an attachment"} = Threads.send_prompt(thread.id, "", thread.user)
    end

    test "closed threads can't be prompted" do
      thread = owned_thread(status: :closed)

      {:error, _} = Threads.send_prompt(thread.id, "do it", thread.user)
    end
  end

  describe "#update_queued_prompt/5" do
    test "it stores the queue the box reports back" do
      thread = owned_thread()
      expect(Control.Test, :update_queued_prompt, fn _, %{id: id}, "p2", :edit, "rewritten" ->
        assert id == thread.id
        {:ok, %{updated: true, queued_prompts: [%{prompt_id: "p2", content: [%{text: %{text: "rewritten"}}]}]}}
      end)

      {:ok, updated} = Threads.update_queued_prompt(thread.id, "p2", :edit, "rewritten", thread.user)
      assert [%{prompt_id: "p2", text: "rewritten"}] = updated.queued_prompts
    end

    test "an edit needs text" do
      thread = owned_thread()

      {:error, "a queued prompt needs text"} = Threads.update_queued_prompt(thread.id, "p2", :edit, "  ", thread.user)
    end

    test "only those who can prompt the thread can change its queue" do
      thread = owned_thread()

      {:error, _} = Threads.update_queued_prompt(thread.id, "p2", :cancel, nil, insert(:user))
    end
  end

  describe "#set_config_option/4" do
    test "it validates against the thread's reported options" do
      thread = owned_thread(config_options: [
        %DevboxInstanceSession.ConfigOption{config_id: "mode", options: [%DevboxInstanceSession.ConfigOption.Value{value: "plan"}]}
      ])

      {:ok, _} = Threads.set_config_option(thread.id, "mode", "plan", thread.user)
      {:error, _} = Threads.set_config_option(thread.id, "mode", "yolo", thread.user)
      {:error, _} = Threads.set_config_option(thread.id, "other", "x", thread.user)
    end

    test "autonomy is capped by the devbox's max" do
      levels = Enum.map(~w(manual auto full), &%DevboxInstanceSession.ConfigOption.Value{value: &1})
      thread = owned_thread(
        agent: :claude,
        config_options: [%DevboxInstanceSession.ConfigOption{config_id: "autonomy", options: levels}],
        devbox_attrs: [autonomy: %Devbox.AutonomyPolicy{max: :auto}],
        instance_attrs: [agent_billing: %{"claude" => "subscription"}]
      )

      {:ok, _} = Threads.set_config_option(thread.id, "autonomy", "manual", thread.user)
      {:ok, _} = Threads.set_config_option(thread.id, "autonomy", "auto", thread.user)
      {:error, msg} = Threads.set_config_option(thread.id, "autonomy", "full", thread.user)
      assert msg =~ "above this devbox's max of auto"
    end

    test "a proxy-billed model option accepts the AI proxy's models" do
      deployment_settings(ai: %{enabled: true, provider: :openai, openai: %{access_token: "key", model: "gpt-5"}})
      thread = owned_thread(
        agent: :claude,
        config_options: [
          %DevboxInstanceSession.ConfigOption{
            config_id: "model",
            category: "model",
            options: [%DevboxInstanceSession.ConfigOption.Value{value: "default"}]
          }
        ],
        devbox_attrs: [agents: [%Devbox.Agent{type: :claude}]]
      )

      {:ok, _} = Threads.set_config_option(thread.id, "model", "openai/gpt-5", thread.user)
      {:ok, _} = Threads.set_config_option(thread.id, "model", "default", thread.user)
      {:error, _} = Threads.set_config_option(thread.id, "model", "anthropic/claude-opus-4-1", thread.user)
    end

    test "auto needs subscription billing" do
      levels = Enum.map(~w(manual auto full), &%DevboxInstanceSession.ConfigOption.Value{value: &1})
      thread = owned_thread(
        agent: :claude,
        config_options: [%DevboxInstanceSession.ConfigOption{config_id: "autonomy", options: levels}],
        devbox_attrs: [autonomy: %Devbox.AutonomyPolicy{max: :full}]
      )

      {:ok, _} = Threads.set_config_option(thread.id, "autonomy", "full", thread.user)
      {:error, msg} = Threads.set_config_option(thread.id, "autonomy", "auto", thread.user)
      assert msg =~ "provider that serves decisions"
    end
  end

  describe "#list_commands/2" do
    test "it falls back to the indexed commands when the cluster is offline" do
      thread = owned_thread(available_commands: [%DevboxInstanceSession.Command{name: "review"}])
      expect(Control.Test, :list_commands, fn _, _ -> {:error, :not_connected} end)

      {:ok, [%{name: "review"}]} = Threads.list_commands(thread.id, thread.user)
    end
  end

  describe "#sessions/2" do
    test "it falls back to the index when the box is suspended" do
      thread = owned_thread()
      expect(Control.Test, :get_sessions, fn _ -> {:error, :suspended} end)

      {:ok, [%{id: id}]} = Threads.sessions(thread.instance_id, thread.user)
      assert id == thread.id
    end
  end

  describe "#timeline/4" do
    test "it resumes a suspended box and types its errors" do
      thread = owned_thread()
      expect(Control.Test, :get_timeline, fn _, "s1", _ -> {:error, :suspended} end)

      {:error, %{extensions: %{code: "INSTANCE_SUSPENDED"}}} = Threads.timeline(thread.instance_id, "s1", %{}, thread.user)
    end

    test "it passes the cursor through and rejects two" do
      thread = owned_thread()
      expect(Control.Test, :get_timeline, fn _, "s1", %{before: 12, limit: 50} -> {:ok, %{entities: [], has_more: true}} end)

      {:ok, %{has_more: true}} = Threads.timeline(thread.instance_id, "s1", %{before: 12, limit: 50}, thread.user)
      {:error, _} = Threads.timeline(thread.instance_id, "s1", %{before: 12, after: 3}, thread.user)
    end
  end

  describe "#respond/3" do
    test "it answers a permission request with an offered option" do
      thread = owned_thread()
      interaction = insert(:devbox_instance_interaction, instance: thread.instance, session: thread)
      expect(Control.Test, :respond, fn _, %{id: id}, %{option_id: "allow", principal: _} ->
        assert id == interaction.id
        :ok
      end)

      {:ok, answered} = Threads.respond(interaction.id, %{option_id: "allow"}, thread.user)

      assert answered.state == :answered
      assert answered.answered_by_id == thread.user_id
      assert answered.response == %{option_id: "allow"} || answered.response == %{"option_id" => "allow"}
    end

    test "it rejects options that weren't offered and answered requests" do
      thread = owned_thread()
      interaction = insert(:devbox_instance_interaction, instance: thread.instance, session: thread)
      answered = insert(:devbox_instance_interaction, instance: thread.instance, state: :answered)

      {:error, _} = Threads.respond(interaction.id, %{option_id: "nope"}, thread.user)
      {:error, _} = Threads.respond(answered.id, %{option_id: "allow"}, thread.user)
    end

    test "it answers elicitations" do
      thread = owned_thread()
      interaction = insert(:devbox_instance_interaction, instance: thread.instance, kind: :form_elicitation, options: [])

      {:ok, answered} = Threads.respond(interaction.id, %{action: :accept, content: %{"name" => "x"}}, thread.user)
      assert answered.state == :answered
    end

    test "answering a workbench MCP approval decides it, without the box" do
      thread = owned_thread(instance_attrs: [writer: true])
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{tool: "exec_k8s_pod", session_id: thread.id, instance_id: thread.instance_id}, thread.instance.workbench, thread.user)
      {:ok, interaction} = Threads.raise_mcp_approval(approval, "exec ls")
      reject(Control.Test, :respond, 3)

      {:ok, answered} = Threads.respond(interaction.id, %{action: :decline}, thread.user)

      assert answered.state == :answered
      assert Console.Repo.get!(Console.Schema.WorkbenchMcpApproval, approval.id).status == :denied
      {:error, _} = Threads.respond(interaction.id, %{action: :accept, content: %{"approve" => true}}, thread.user)
    end

    test "a devbox owner who can't write the workbench can't approve its MCP edits" do
      thread = owned_thread()
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{tool: "exec_k8s_pod", session_id: thread.id, instance_id: thread.instance_id}, thread.instance.workbench, thread.user)
      {:ok, interaction} = Threads.raise_mcp_approval(approval, "exec ls")

      {:error, _} = Threads.respond(interaction.id, %{action: :accept, content: %{"approve" => true}}, thread.user)
      assert Console.Repo.get!(Console.Schema.WorkbenchMcpApproval, approval.id).status == :pending
    end

    test "a question that expired in a restart is answered as a prompt to its thread" do
      thread = owned_thread()
      interaction = insert(:devbox_instance_interaction,
        instance: thread.instance,
        session: thread,
        kind: :form_elicitation,
        state: :expired,
        options: [],
        message: "Rewrite the PR description?",
        requested_schema: %{"properties" => %{"question_0" => %{"title" => "PR body", "oneOf" => []}}}
      )
      reject(Control.Test, :respond, 3)
      expect(Control.Test, :send_prompt, fn _, %{id: id}, [%{"type" => "text", "text" => text}], [], opts ->
        assert id == thread.id
        # the claim's own prompt id, so a resend after a restart isn't taken twice
        assert opts[:prompt_id] == refetch(interaction).late_answer_prompt_id
        assert opts[:prompt_id]
        assert text =~ ~s(Earlier you asked: "Rewrite the PR description?")
        assert text =~ "restarted"
        assert text =~ "My answer: PR body: Append a section"
        :ok
      end)

      {:ok, answered} = Threads.respond(interaction.id, %{action: :accept, content: %{"question_0" => "Append a section"}}, thread.user)

      assert answered.state == :answered
      assert answered.answered_by_id == thread.user_id
      refute answered.late_answer_pending_at
      {:error, _} = Threads.respond(interaction.id, %{action: :accept, content: %{"question_0" => "again"}}, thread.user)
    end

    test "a late answer whose prompt a restart cut off is sent again, with the same prompt id" do
      thread = owned_thread()
      claimed_at = Timex.shift(Timex.now(), minutes: -10)
      interaction = insert(:devbox_instance_interaction,
        instance: thread.instance,
        session: thread,
        kind: :form_elicitation,
        state: :answered,
        options: [],
        message: "Rewrite the PR description?",
        requested_schema: %{"properties" => %{"question_0" => %{"title" => "PR body", "oneOf" => []}}},
        response: %{"action" => "accept", "content" => %{"question_0" => "Append a section"}},
        answered_by: thread.user,
        answered_at: claimed_at,
        late_answer_pending_at: claimed_at,
        late_answer_prompt_id: "prompt-a"
      )
      # claimed just now: its request may still be delivering it
      in_flight = insert(:devbox_instance_interaction, instance: thread.instance, session: thread, state: :answered,
        answered_by: thread.user, answered_at: Timex.now(), late_answer_pending_at: Timex.now())
      expect(Control.Test, :send_prompt, fn _, %{id: id}, [%{"type" => "text", "text" => text}], [], opts ->
        assert id == thread.id
        assert opts[:prompt_id] == "prompt-a"
        assert text =~ "My answer: PR body: Append a section"
        :ok
      end)

      :ok = Threads.deliver_late_answers()

      delivered = refetch(interaction)
      assert delivered.state == :answered
      refute delivered.late_answer_pending_at
      assert refetch(in_flight).late_answer_pending_at
    end

    test "a cut-off late answer that still can't be sent is given back to be answered again" do
      thread = owned_thread()
      claimed_at = Timex.shift(Timex.now(), minutes: -10)
      interaction = insert(:devbox_instance_interaction, instance: thread.instance, session: thread, state: :answered,
        response: %{"option_id" => "allow"}, answered_by: thread.user, answered_at: claimed_at, late_answer_pending_at: claimed_at,
        late_answer_prompt_id: "prompt-a")
      expect(Control.Test, :send_prompt, fn _, _, _, _, _ -> {:error, "the box couldn't wake"} end)

      :ok = Threads.deliver_late_answers()

      released = refetch(interaction)
      assert released.state == :expired
      refute released.late_answer_pending_at
      refute released.late_answer_prompt_id
      refute released.answered_by_id

      # the box may have taken the first answer after all: a new one must not reuse its prompt id, or the box would
      # drop it as a duplicate
      expect(Control.Test, :send_prompt, fn _, _, _, _, opts ->
        assert opts[:prompt_id]
        refute opts[:prompt_id] == "prompt-a"
        :ok
      end)
      {:ok, answered} = Threads.respond(interaction.id, %{option_id: "allow"}, thread.user)
      assert answered.state == :answered
    end

    test "a late answer is claimed before its prompt waits on the box, and given back if the prompt fails" do
      thread = owned_thread()
      interaction = insert(:devbox_instance_interaction, instance: thread.instance, session: thread, state: :expired)
      # the box can't take the prompt (say its wake failed): the request stays answerable
      expect(Control.Test, :send_prompt, fn _, _, _, _, _ ->
        # claimed already, so nothing has to hold the row's lock while the prompt waits for the box to wake
        claimed = refetch(interaction)
        assert claimed.state == :answered
        assert claimed.answered_by_id == thread.user_id
        {:error, "the box couldn't wake"}
      end)

      {:error, _} = Threads.respond(interaction.id, %{option_id: "allow"}, thread.user)

      released = refetch(interaction)
      assert released.state == :expired
      refute released.answered_by_id
      refute released.response

      expect(Control.Test, :send_prompt, fn _, _, _, _, _ -> :ok end)
      {:ok, answered} = Threads.respond(interaction.id, %{option_id: "allow"}, thread.user)
      assert answered.state == :answered
    end

    test "a subagent's expired approval is answered in the thread that started the subagent" do
      thread = owned_thread()
      subagent = insert(:devbox_instance_session, instance: thread.instance, kind: :subagent, parent: thread)
      interaction = insert(:devbox_instance_interaction, instance: thread.instance, session: subagent, state: :expired,
        title: "run `make test`")
      expect(Control.Test, :send_prompt, fn _, %{id: id}, [%{"type" => "text", "text" => text}], [], _ ->
        assert id == thread.id
        assert text =~ "may I run `make test`?"
        assert text =~ "My answer: Allow"
        :ok
      end)

      {:ok, answered} = Threads.respond(interaction.id, %{option_id: "allow"}, thread.user)
      assert answered.state == :answered
    end
  end

  describe "#add_repository/3" do
    test "it adds allowed repositories" do
      inst = owned_instance(devbox_attrs: [allowed_repositories: ["https://github.com/pluralsh/console"]])

      {:ok, updated} = Threads.add_repository(inst.id, "https://github.com/pluralsh/console.git", inst.user)
      assert updated.repositories == ["https://github.com/pluralsh/console.git"]

      {:error, _} = Threads.add_repository(inst.id, "https://github.com/other/repo", inst.user)
    end
  end

  describe "#importable_sessions/2" do
    test "it filters out sessions console already tracks" do
      thread = owned_thread(acp_session_id: "known")
      expect(Control.Test, :list_sessions, fn _ -> {:ok, [%{session_id: "known"}, %{session_id: "new"}]} end)

      {:ok, [%{session_id: "new"}]} = Threads.importable_sessions(thread.instance_id, thread.user)
    end
  end

  describe "#import_thread/3" do
    test "it imports an Antigravity conversation from the directory returned by session/list" do
      deployment_settings(ai: %{
        enabled: true, provider: :vertex,
        vertex: %{project: "project", location: "us-central1", model: "gemini-a"}
      })
      agent = %Devbox.Agent{
        type: :agy, probe_status: :ok, default: true,
        session_capabilities: %Devbox.Agent.SessionCapabilities{list: true, load: true}
      }
      inst = owned_instance(agent: :agy, devbox_attrs: [agents: [agent], autonomy: %Devbox.AutonomyPolicy{default: :full, max: :full}])
      session = %{agent: :agy, session_id: "native", title: "Native conversation", cwd: "/home/dev/checkout"}
      expect(Control.Test, :list_sessions, fn _ -> {:ok, [session]} end)
      expect(Control.Test, :import_thread, fn _, thread ->
        assert thread.cwd == "~/checkout"
        assert thread.acp_session_id == "native"
        {:ok, %{}}
      end)
      assert {:ok, [listed]} = Threads.importable_sessions(inst.id, inst.user)
      assert {:ok, %{imported: true, agent: :agy}} = Threads.import_thread(listed, inst.id, inst.user)
    end

    test "it imports a session as a thread" do
      inst = owned_instance()

      {:ok, thread} = Threads.import_thread(%{agent: :claude, session_id: "outside", title: "external"}, inst.id, inst.user)

      assert thread.imported
      assert thread.acp_session_id == "outside"
    end
  end

  describe "#import_agent_run/3" do
    test "it rejects a repository the devbox does not allow" do
      inst = owned_instance(writer: true, devbox_attrs: [allowed_repositories: ["https://github.com/other/repo"]])
      run = insert(:agent_run, user: inst.user, repository: "https://github.com/pluralsh/console.git")
      insert(:agent_run_upload, agent_run: run)
      stub_session("claude", "sess-imported")

      {:error, message} = Threads.import_agent_run(run.id, inst.id, inst.user)

      assert message =~ "not allowed"
    end

    test "it rejects a session recorded by a different agent" do
      inst = owned_instance(writer: true)
      run = insert(:agent_run, user: inst.user)
      insert(:agent_run_upload, agent_run: run)
      stub_session("codex", "sess-imported")

      {:error, message} = Threads.import_agent_run(run.id, inst.id, inst.user)

      assert message =~ "codex"
    end

    test "it checks out the repository and imports the manifest session" do
      inst = owned_instance(writer: true)
      run = insert(:agent_run, user: inst.user, prompt: "fix the login", repository: "https://github.com/pluralsh/console.git")
      insert(:agent_run_upload, agent_run: run)
      stub_session("claude", "sess-imported")
      expect(Control.Test, :list_repositories, fn _ ->
        {:ok, [%{path: "/home/dev/console", remote: "https://github.com/pluralsh/console.git"}]}
      end)
      expect(Control.Test, :seed_agent_session, fn %{id: id}, %{agent: :claude, cwd: cwd, session_url: url} ->
        assert id == inst.id
        assert cwd == "~/console"
        assert url == "https://uploads.test/session.tar.gz"
        :ok
      end)
      expect(Control.Test, :import_thread, fn _, thread ->
        assert thread.acp_session_id == "sess-imported"
        assert thread.cwd == "~/console"
        assert thread.title == "fix the login"
        :ok
      end)

      {:ok, thread} = Threads.import_agent_run(run.id, inst.id, inst.user)

      assert thread.imported
      assert thread.acp_session_id == "sess-imported"
      assert thread.cwd == "~/console"
      assert thread.title == "fix the login"
    end

    test "it clones a repository that is not checked out yet" do
      inst = owned_instance(writer: true)
      run = insert(:agent_run, user: inst.user, repository: "https://github.com/pluralsh/console.git")
      insert(:agent_run_upload, agent_run: run)
      stub_session("claude", "sess-cloned")
      expect(Control.Test, :list_repositories, fn _ -> {:ok, []} end)
      expect(Control.Test, :add_repository, fn %{id: id}, repo ->
        assert id == inst.id
        assert repo == "https://github.com/pluralsh/console.git"
        :ok
      end)
      expect(Control.Test, :list_repositories, fn _ ->
        {:ok, [%{path: "/home/dev/console", remote: "https://github.com/pluralsh/console.git"}]}
      end)
      expect(Control.Test, :seed_agent_session, fn _, %{cwd: "~/console"} -> :ok end)
      expect(Control.Test, :import_thread, fn _, thread ->
        assert thread.acp_session_id == "sess-cloned"
        assert thread.cwd == "~/console"
        :ok
      end)

      {:ok, thread} = Threads.import_agent_run(run.id, inst.id, inst.user)

      assert thread.cwd == "~/console"
      assert thread.acp_session_id == "sess-cloned"
    end

    test "it does not seed a session that is already a thread" do
      inst = owned_instance(writer: true)
      run = insert(:agent_run, user: inst.user, repository: "https://github.com/pluralsh/console.git")
      insert(:agent_run_upload, agent_run: run)
      insert(:devbox_instance_session, instance: inst, user: inst.user, acp_session_id: "sess-imported", agent: :claude)
      stub_session("claude", "sess-imported")

      {:error, message} = Threads.import_agent_run(run.id, inst.id, inst.user)

      assert message =~ "already imported"
    end
  end

  describe "#compatible_instances/2" do
    test "it lists running writable instances whose agent can import" do
      inst = owned_instance(writer: true)
      _ended = owned_instance(workbench_attrs: [write_bindings: []], status: :suspended, user: inst.user)
      for mode <- ~w(subscription api_key) do
        insert(:devbox_instance, user: insert(:user), status: :running, workbench: inst.workbench,
          devbox: inst.devbox, agent_billing: %{"agy" => %{"billing" => mode}})
      end
      other = insert(:user)
      _readable = insert(:devbox_instance, user: other, status: :running, workbench: insert(:workbench, read_bindings: [%{user_id: inst.user_id}]))

      {:ok, [listed]} = Threads.compatible_instances(:claude, inst.user)

      assert listed.id == inst.id
    end

    test "global read access does not list instances the user cannot write" do
      user = insert(:user)
      deployment_settings(read_bindings: [%{user_id: user.id}])
      writable = owned_instance(writer: true, user: user)
      _readable = insert(:devbox_instance, status: :running, user: insert(:user), workbench: insert(:workbench, read_bindings: [%{user_id: user.id}]))

      {:ok, [listed]} = Threads.compatible_instances(:claude, user)

      assert listed.id == writable.id
    end
  end

  defp owned_instance(attrs \\ []) do
    {writer, attrs} = Keyword.pop(attrs, :writer, false)
    user = attrs[:user] || insert(:user)
    {wb_attrs, attrs} = Keyword.pop(attrs, :workbench_attrs, [])
    {devbox_attrs, attrs} = Keyword.pop(attrs, :devbox_attrs, [])
    wb_attrs = Keyword.put(wb_attrs, :read_bindings, [%{user_id: user.id}])
    wb_attrs = if writer, do: Keyword.put_new(wb_attrs, :write_bindings, [%{user_id: user.id}]), else: wb_attrs
    wb = insert(:workbench, wb_attrs)
    insert(:devbox_instance, Keyword.merge(attrs, user: user, workbench: wb, devbox: insert(:devbox, devbox_attrs)))
    |> Console.Repo.preload([:user])
  end

  defp stub_session(provider, session_id) do
    expect(Console.Uploads, :url, fn _, _, _ -> "https://uploads.test/session.tar.gz" end)
    expect(Req, :get, fn "https://uploads.test/session.tar.gz", _ ->
      {:ok, %Req.Response{status: 200, body: session_tar(provider, session_id)}}
    end)
  end

  defp session_tar(provider, session_id) do
    manifest = Jason.encode!(%{
      "version" => 1,
      "provider" => provider,
      "session" => %{"id" => session_id, "archivePath" => "projects"}
    })
    path = Path.join(System.tmp_dir!(), "session-#{System.unique_integer([:positive])}.tar.gz")
    :ok = :erl_tar.create(String.to_charlist(path), [
      {~c"projects/extra.jsonl", "{}"},
      {~c"manifest.json", manifest}
    ], [:compressed])
    body = File.read!(path)
    File.rm!(path)
    body
  end

  defp owned_thread(attrs \\ []) do
    {devbox_attrs, attrs} = Keyword.pop(attrs, :devbox_attrs, [])
    {inst_attrs, attrs} = Keyword.pop(attrs, :instance_attrs, [])
    inst = owned_instance(Keyword.put(inst_attrs, :devbox_attrs, devbox_attrs))
    insert(:devbox_instance_session, Keyword.merge(attrs, instance: inst, user: inst.user))
  end
end
