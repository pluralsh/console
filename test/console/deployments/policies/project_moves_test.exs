defmodule Console.Deployments.Policies.ProjectMovesTest do
  @moduledoc """
  A change to a saved record needs write on it both where it is and where it goes: it can't be moved into a project
  you can't write, nor taken over from one you can't by moving it into your own
  """
  use Console.DataCase, async: true
  alias Console.Deployments.{Clusters, Flows, Workbenches}

  setup do
    user = insert(:user)
    mine = insert(:project, write_bindings: [%{user_id: user.id}])
    {:ok, user: user, mine: mine, theirs: insert(:project)}
  end

  describe "moving a record somewhere you can't write" do
    test "workbenches", %{user: user, mine: mine, theirs: theirs} do
      workbench = insert(:workbench, project: mine)

      {:error, _} = Workbenches.update_workbench(%{project_id: theirs.id}, workbench.id, user)
      assert Console.Repo.reload!(workbench).project_id == mine.id
      {:ok, _} = Workbenches.update_workbench(%{description: "still here"}, workbench.id, user)
    end

    test "even for a writer bound to the record itself", %{user: user, theirs: theirs} do
      workbench = insert(:workbench, project: insert(:project), write_bindings: [%{user_id: user.id}])

      {:error, _} = Workbenches.update_workbench(%{project_id: theirs.id, write_bindings: []}, workbench.id, user)
      {:error, _} = Workbenches.update_workbench(%{project_id: theirs.id}, workbench.id, user)
      {:ok, _} = Workbenches.update_workbench(%{description: "still mine to edit"}, workbench.id, user)
    end

    test "admins can move records anywhere", %{mine: mine, theirs: theirs} do
      workbench = insert(:workbench, project: mine)

      {:ok, moved} = Workbenches.update_workbench(%{project_id: theirs.id}, workbench.id, admin_user())
      assert moved.project_id == theirs.id
    end

    test "workbench tools", %{user: user, mine: mine, theirs: theirs} do
      tool = insert(:workbench_tool, project: mine)

      {:error, _} = Workbenches.update_tool(%{project_id: theirs.id}, tool.id, user)
      assert Console.Repo.reload!(tool).project_id == mine.id
    end

    test "flows", %{user: user, mine: mine, theirs: theirs} do
      flow = insert(:flow, project: mine)

      {:error, _} = Flows.update_flow(%{project_id: theirs.id}, flow.id, user)
      assert Console.Repo.reload!(flow).project_id == mine.id
    end
  end

  describe "taking a record over by moving it into your project" do
    test "cluster iso images", %{user: user, mine: mine, theirs: theirs} do
      image = insert(:cluster_iso_image, project: theirs)

      {:error, _} = Clusters.update_cluster_iso_image(%{project_id: mine.id}, image.id, user)
      assert Console.Repo.reload!(image).project_id == theirs.id
    end

    test "cluster registrations", %{user: user, mine: mine, theirs: theirs} do
      registration = insert(:cluster_registration, project: theirs)

      {:error, _} = Clusters.update_cluster_registration(%{name: "edge", handle: "edge", project_id: mine.id}, registration.id, user)
      assert Console.Repo.reload!(registration).project_id == theirs.id
    end
  end
end
