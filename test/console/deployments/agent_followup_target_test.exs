defmodule Console.Deployments.AgentFollowupTargetTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Deployments.Agents
  alias Console.Devboxes.PullRequests

  @repo "https://github.com/acme/widgets.git"
  @url "https://github.com/acme/widgets/pull/7"

  test "devbox follow-ups verify the assigned branches at admission, push and reprompt" do
    user = insert(:user)
    conn = insert(:scm_connection)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    activity = insert(:workbench_job_activity, workbench_job: insert(:workbench_job, workbench: wb, user: user))
    box = insert(:devbox, create_bindings: [%{user_id: user.id}], allowed_repositories: [@repo])
    insert(:devbox_scm_connection, devbox: box, connection: conn)
    insert(:workbench_devbox, workbench: wb, devbox: box)
    runtime = insert(:agent_runtime, cluster: box.cluster, runner_type: :devbox, devbox: box, connection: conn, create_bindings: [%{user_id: user.id}])
    attrs = %{mode: :write, repository: @repo, followup: true, followup_pr_url: @url, prompt: "Update the existing PR", activity: activity}
    stub(Tentacat.Pulls, :find, fn _, "acme", "widgets", "7" ->
      send(self(), :pr_requested)
      {200, %{"html_url" => @url, "title" => "Widgets",
        "head" => %{"repo" => %{"id" => 2}, "ref" => "feature/widgets"},
        "base" => %{"repo" => %{"id" => 2}, "ref" => "release"}}, nil}
    end)
    runtime |> Ecto.Changeset.change(allowed_repositories: ["https://github.com:8443/acme/widgets.git"]) |> Repo.update!()
    assert {:error, "repository is not allowed for this runtime" <> _} = Agents.create_agent_run(attrs, runtime.id, user)
    refute_received :pr_requested
    runtime |> refetch() |> Ecto.Changeset.change(allowed_repositories: [@repo]) |> Repo.update!()
    assert {:error, _} = Agents.create_agent_run(Map.put(attrs, :head_branch, "unrelated"), runtime.id, user)
    assert {:ok, run} = Agents.create_agent_run(attrs, runtime.id, user)
    assert {run.head_branch, run.branch} == {"feature/widgets", "release"}
    assert {:ok, updated} = Agents.update_agent_run(%{status: :running, head_branch: "other", followup_pr_url: "https://github.com/acme/widgets/pull/8"}, run.id, box.cluster)
    assert {updated.head_branch, updated.followup_pr_url} == {"feature/widgets", @url}
    inst = Console.Devboxes.get_instance!(run.devbox_instance_id)
    thread = insert(:devbox_instance_session, instance: inst, user: user)
    Repo.update!(Ecto.Changeset.change(updated, devbox_instance_session_id: thread.id, status: :babysitting))
    assert {:ok, %{}} = PullRequests.authorize_push(inst.id, @repo, "feature/widgets", box.cluster)
    assert {:error, _} = PullRequests.authorize_push(inst.id, @repo, "unrelated", box.cluster)
    stub(Tentacat.Pulls, :find, fn _, _, _, _ ->
      {200, %{"html_url" => @url, "title" => "Widgets",
        "head" => %{"repo" => %{"id" => 55}, "ref" => "feature/widgets"},
        "base" => %{"repo" => %{"id" => 2}, "ref" => "release"}}, nil}
    end)
    assert {:error, _} = PullRequests.authorize_push(inst.id, @repo, "feature/widgets", box.cluster)
    Repo.update!(Ecto.Changeset.change(inst, status: :suspended))
    terminal = Repo.update!(Ecto.Changeset.change(refetch(run), status: :successful))
    assert {:error, _} = Agents.create_prompt("continue", terminal.id, user)
    assert refetch(terminal).status == :successful
  end
end
