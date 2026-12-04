defmodule Console.Devboxes.SummaryTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes.Summary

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

      expect(Console.AI.OpenAI, :completion, fn _, messages, _ ->
        prompt = inspect(messages)
        assert prompt =~ "Fix the flaky ingest test"
        assert prompt =~ "Bump the chart"
        assert prompt =~ "fix: ingest race"
        refute prompt =~ "Old title"
        refute prompt =~ "A deleted thread"
        {:ok, " Fixing the ingest race; a pull request is open. \n"}
      end)

      {:ok, summarized} = Summary.summarize_instance(inst.id, inst.user)

      assert summarized.summary == "Fixing the ingest race; a pull request is open."
      assert summarized.summarized_at
      assert_receive {:event, %Console.PubSub.DevboxInstanceUpdated{item: %{id: id}}}
      assert id == inst.id
    end

    test "a summary already covering the latest activity isn't rewritten within a minute" do
      inst = owned_instance(
        last_activity_at: Timex.shift(Timex.now(), minutes: -5),
        summary: "already written",
        summarized_at: Timex.now()
      )
      insert(:devbox_instance_session, instance: inst, title: "a thread")
      reject(Console.AI.OpenAI, :completion, 3)

      {:ok, same} = Summary.summarize_instance(inst.id, inst.user)

      assert same.summary == "already written"
    end

    test "an instance without threads is left alone" do
      inst = owned_instance(last_activity_at: Timex.now())
      reject(Console.AI.OpenAI, :completion, 3)

      {:ok, same} = Summary.summarize_instance(inst.id, inst.user)

      refute same.summary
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

  describe "#summarize_stale/0" do
    test "it summarizes instances whose activity settled past their last summary" do
      settled = Timex.shift(Timex.now(), minutes: -30)
      stale = owned_instance(last_activity_at: settled, summarized_at: Timex.shift(settled, minutes: -30))
      never = owned_instance(last_activity_at: settled)
      fresh = owned_instance(last_activity_at: settled, summarized_at: Timex.shift(settled, minutes: 5), summary: "fresh")
      busy = owned_instance(last_activity_at: Timex.now())
      for inst <- [stale, never, fresh, busy],
        do: insert(:devbox_instance_session, instance: inst, title: "thread of #{inst.name}")

      expect(Console.AI.OpenAI, :completion, 2, fn _, messages, _ ->
        prompt = inspect(messages)
        refute prompt =~ "thread of #{fresh.name}"
        refute prompt =~ "thread of #{busy.name}"
        {:ok, "summarized"}
      end)

      :ok = Summary.summarize_stale()

      assert refetch(stale).summary == "summarized"
      assert refetch(never).summary == "summarized"
      assert refetch(fresh).summary == "fresh"
      refute refetch(busy).summary
    end
  end

  defp owned_instance(attrs \\ []) do
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    insert(:devbox_instance, Keyword.merge(attrs, user: user, workbench: wb))
    |> Console.Repo.preload([:user])
  end
end
