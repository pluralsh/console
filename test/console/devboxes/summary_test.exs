defmodule Console.Devboxes.SummaryTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes.Summary
  alias Console.Schema.{DevboxInstance, DevboxInstanceSession}

  setup context do
    deployment_settings(ai: %{enabled: !context[:ai_disabled], provider: :openai, openai: %{access_token: "key"}})
    :ok
  end

  describe "#summarize_instance/2" do
    test "it summarizes the instance from its threads' titles and pull requests" do
      inst = owned_instance(last_activity_at: Timex.now())
      insert(:devbox_instance_session, instance: inst, title: "Fix the flaky ingest test", last_activity_at: Timex.now())
      insert(:devbox_instance_session, instance: inst, title: "Old title", user_title: "Bump the chart")
      insert(:devbox_instance_session, instance: inst, title: "A deleted thread", status: :deleted)
      insert(:pull_request, devbox_instance: inst, title: "fix: ingest race", url: "https://github.com/pluralsh/console/pull/1")

      summarizes(fn messages ->
        prompt = inspect(messages)
        assert prompt =~ "Fix the flaky ingest test"
        assert prompt =~ "Bump the chart"
        assert prompt =~ "fix: ingest race"
        refute prompt =~ "Old title"
        refute prompt =~ "A deleted thread"
        {" Fixing the ingest race; a pull request is open. \n", "Fixing the ingest race."}
      end)

      {:ok, summarized} = Summary.summarize_instance(inst.id, inst.user)

      assert summarized.summary == "Fixing the ingest race; a pull request is open."
      assert summarized.short_summary == "Fixing the ingest race"
      assert summarized.summarized_at
      assert_receive {:event, %Console.PubSub.DevboxInstanceUpdated{item: %{id: id}}}
      assert id == inst.id
    end

    test "a summary still covering every thread isn't rewritten within a minute" do
      inst = owned_instance(summary: "already written", summarized_at: Timex.now())
      insert(:devbox_instance_session, instance: inst, title: "a thread", summary_changed_at: Timex.shift(Timex.now(), minutes: -5))
      reject(Console.AI.OpenAI, :tool_call, 4)

      {:ok, same} = Summary.summarize_instance(inst.id, inst.user)

      assert same.summary == "already written"
    end

    test "a thread that changed since the summary gets it rewritten" do
      inst = owned_instance(summary: "already written", summarized_at: Timex.shift(Timex.now(), seconds: -10))
      insert(:devbox_instance_session, instance: inst, title: "a new title", summary_changed_at: Timex.now())
      summarizes(fn _ -> {"rewritten", "short"} end)

      {:ok, rewritten} = Summary.summarize_instance(inst.id, inst.user)

      assert rewritten.summary == "rewritten"
    end

    test "an instance without titled threads is marked summarized, and left without a summary" do
      inst = owned_instance(next_summary_at: Timex.now())
      insert(:devbox_instance_session, instance: inst, title: nil, summary_changed_at: Timex.now())
      reject(Console.AI.OpenAI, :tool_call, 4)

      {:ok, same} = Summary.summarize_instance(inst.id, inst.user)

      refute same.summary
      assert same.summarized_at
      refute same.next_summary_at
    end

    test "without tool calls (Ollama), a plain completion writes both summaries" do
      inst = owned_instance()
      insert(:devbox_instance_session, instance: inst, title: "Fix the flaky ingest test", summary_changed_at: Timex.now())
      stub(Console.AI.Provider, :tools?, fn -> false end)
      reject(Console.AI.OpenAI, :tool_call, 4)
      expect(Console.AI.OpenAI, :completion, fn _, _, _ ->
        {:ok, "Fixing the flaky ingest test.\n\nThe box has been fixing the flaky ingest test in console; a PR is open."}
      end)

      {:ok, summarized} = Summary.summarize_instance(inst.id, inst.user)

      assert summarized.short_summary == "Fixing the flaky ingest test"
      assert summarized.summary == "The box has been fixing the flaky ingest test in console; a PR is open."
    end

    test "a short summary that runs long is cut to fit rather than failing the save" do
      inst = owned_instance()
      insert(:devbox_instance_session, instance: inst, title: "t", summary_changed_at: Timex.now())
      summarizes(fn _ -> {"the long one", String.duplicate("word ", 100)} end)

      {:ok, summarized} = Summary.summarize_instance(inst.id, inst.user)

      assert summarized.summary == "the long one"
      assert String.length(summarized.short_summary) == 200
      assert String.ends_with?(summarized.short_summary, "…")
    end

    test "users who can't read the instance can't summarize it" do
      inst = owned_instance()

      {:error, _} = Summary.summarize_instance(inst.id, insert(:user))
    end

    @tag :ai_disabled
    test "it errors without AI enabled" do
      inst = owned_instance()

      {:error, msg} = Summary.summarize_instance(inst.id, inst.user)

      assert msg =~ "AI isn't enabled"
    end
  end

  describe "scheduling" do
    test "a thread's summary changing schedules its instance's, which further changes don't push out" do
      inst = owned_instance()

      {:ok, thread} =
        %DevboxInstanceSession{instance_id: inst.id, kind: :thread}
        |> DevboxInstanceSession.changeset(%{status: :active, title: "Fix the flaky test"})
        |> Repo.insert()

      assert thread.summary_changed_at
      %{next_summary_at: at} = refetch(inst)
      assert Timex.after?(at, Timex.shift(Timex.now(), seconds: 30))
      assert Timex.before?(at, Timex.shift(Timex.now(), seconds: 200))

      {:ok, _} = thread |> DevboxInstanceSession.changeset(%{user_title: "Renamed"}) |> Repo.update()
      assert refetch(inst).next_summary_at == at
    end

    test "per-turn thread changes don't schedule a summary" do
      inst = owned_instance()
      thread = insert(:devbox_instance_session, instance: inst, title: "a thread")

      {:ok, updated} =
        thread
        |> DevboxInstanceSession.changeset(%{status: :waiting, foreground_state: :running, last_activity_at: Timex.now()})
        |> Repo.update()

      refute updated.summary_changed_at
      refute refetch(inst).next_summary_at
    end

    test "it polls instances due a summary with a thread changed since their last one" do
      past = Timex.shift(Timex.now(), minutes: -1)
      due = owned_instance(next_summary_at: past)
      covered = owned_instance(next_summary_at: past, summarized_at: Timex.now(), short_summary: "covered")
      later = owned_instance(next_summary_at: Timex.shift(Timex.now(), minutes: 5))
      for inst <- [due, covered, later],
        do: insert(:devbox_instance_session, instance: inst, title: "t", summary_changed_at: Timex.shift(past, minutes: -1))

      assert ids_equal(Summary.pollable(10), [due])
    end

    test "a live box that was never summarized is polled once it has a titled thread, scheduled or not" do
      unscheduled = owned_instance(status: :suspended)
      insert(:devbox_instance_session, instance: unscheduled, title: "from before scheduling")
      ended = owned_instance(status: :completed)
      insert(:devbox_instance_session, instance: ended, title: "t")
      untitled = owned_instance()
      insert(:devbox_instance_session, instance: untitled, title: nil)
      summarized = owned_instance(summarized_at: Timex.now(), summary: "done", short_summary: "done")
      insert(:devbox_instance_session, instance: summarized, title: "t")
      # summarized before short summaries existed
      long_only = owned_instance(summarized_at: Timex.now(), summary: "a long one")
      insert(:devbox_instance_session, instance: long_only, title: "t")

      assert ids_equal(Summary.pollable(10), [unscheduled, long_only])

      summarizes(2, fn _ -> {"long", "short"} end)
      {:ok, _} = Summary.summarize_due(unscheduled)
      {:ok, %{short_summary: "short"}} = Summary.summarize_due(long_only)
      assert Summary.pollable(10) == []
    end

    @tag :ai_disabled
    test "nothing is polled without AI enabled" do
      inst = owned_instance(next_summary_at: Timex.shift(Timex.now(), minutes: -1))
      insert(:devbox_instance_session, instance: inst, title: "t", summary_changed_at: Timex.now())

      assert Summary.pollable(10) == []
    end

    test "a summarized instance is unscheduled, unless a thread changed while its summary was written" do
      quiet = owned_instance(next_summary_at: Timex.now())
      insert(:devbox_instance_session, instance: quiet, title: "t", summary_changed_at: Timex.shift(Timex.now(), minutes: -1))
      busy = owned_instance(next_summary_at: Timex.now())
      thread = insert(:devbox_instance_session, instance: busy, title: "t", summary_changed_at: Timex.shift(Timex.now(), minutes: -1))

      summarizes(fn _ -> {"quiet", "short"} end)
      {:ok, summarized} = Summary.summarize_due(quiet)
      assert summarized.summary == "quiet"
      refute summarized.next_summary_at

      summarizes(fn _ ->
        # the agent retitles its thread while the summary is being written
        thread
        |> DevboxInstanceSession.changeset(%{title: "a new title"})
        |> Repo.update!()
        {"busy", "short"}
      end)
      {:ok, summarized} = Summary.summarize_due(busy)
      assert summarized.summary == "busy"
      assert summarized.next_summary_at
      assert ids_equal(Summary.pollable(10), [])
    end

    test "a summary started before the one already saved doesn't replace it" do
      inst = owned_instance()
      insert(:devbox_instance_session, instance: inst, title: "t", summary_changed_at: Timex.now())

      summarizes(fn _ ->
        # a refresh that started later finishes first
        refetch(inst)
        |> DevboxInstance.changeset(%{summary: "newer", summarized_at: Timex.shift(Timex.now(), seconds: 5)})
        |> Repo.update!()
        {"older", "short"}
      end)

      {:ok, kept} = Summary.summarize(inst)

      assert kept.summary == "newer"
    end
  end

  defp summarizes(n \\ 1, fun) do
    expect(Console.AI.OpenAI, :tool_call, n, fn _, messages, [Console.AI.Tools.DevboxSummary], _ ->
      {long, short} = fun.(messages)
      {:ok, [%Console.AI.Tool{name: "plural_devbox_summary", arguments: %{"summary" => long, "short_summary" => short}}]}
    end)
  end

  defp owned_instance(attrs \\ []) do
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    insert(:devbox_instance, Keyword.merge(attrs, user: user, workbench: wb))
    |> Console.Repo.preload([:user])
  end
end
