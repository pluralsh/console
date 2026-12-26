defmodule ConsoleWeb.OpenAPI.AI.DevboxControllerTest do
  use ConsoleWeb.ConnCase, async: true
  use Mimic
  alias Console.Devboxes.Control

  describe "devboxes" do
    test "admins can list and fetch devboxes", %{conn: conn} do
      devbox = insert(:devbox)
      wb = insert(:workbench)
      attached = insert(:devbox)
      insert(:workbench_devbox, workbench: wb, devbox: attached)

      %{"data" => found} =
        conn
        |> add_auth_headers(admin_user())
        |> get("/v1/api/ai/devboxes")
        |> json_response(200)
      assert ids_equal(found, [devbox, attached])

      %{"data" => [found]} =
        conn
        |> add_auth_headers(admin_user())
        |> get("/v1/api/ai/devboxes?workbench_id=#{wb.id}")
        |> json_response(200)
      assert found["id"] == attached.id

      found =
        conn
        |> add_auth_headers(admin_user())
        |> get("/v1/api/ai/devboxes/#{devbox.id}")
        |> json_response(200)
      assert found["id"] == devbox.id
      assert found["name"] == devbox.name
    end

    test "other users can't list devboxes", %{conn: conn} do
      insert(:devbox)

      conn
      |> add_auth_headers(insert(:user))
      |> get("/v1/api/ai/devboxes")
      |> json_response(403)
    end
  end

  describe "instances" do
    test "workbench readers list the instances they can see, live ones by default", %{conn: conn} do
      user = insert(:user)
      wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
      live = insert(:devbox_instance, workbench: wb, status: :running)
      ended = insert(:devbox_instance, workbench: wb, status: :completed)
      # someone else's personal instance is never listed
      insert(:devbox_instance, workbench: wb, status: :running, agent_billing: %{"agy" => %{"billing" => "api_key"}})
      insert(:devbox_instance, status: :running)

      list = fn query ->
        %{"data" => found} =
          conn
          |> add_auth_headers(user)
          |> get("/v1/api/ai/workbenches/#{wb.id}/devboxes/instances#{query}")
          |> json_response(200)
        found
      end

      assert ids_equal(list.(""), [live])
      assert ids_equal(list.("?include_ended=true"), [live, ended])
      assert ids_equal(list.("?status=completed"), [ended])
    end

    test "users who can't read the workbench can't list its instances", %{conn: conn} do
      wb = insert(:workbench)

      conn
      |> add_auth_headers(insert(:user))
      |> get("/v1/api/ai/workbenches/#{wb.id}/devboxes/instances")
      |> json_response(403)
    end

    test "an instance can be fetched by those who can read it", %{conn: conn} do
      inst = owned_instance(summary: "doing things")

      found =
        conn
        |> add_auth_headers(inst.user)
        |> get("/v1/api/ai/devboxes/instances/#{inst.id}")
        |> json_response(200)
      assert found["id"] == inst.id
      assert found["summary"] == "doing things"
      assert found["workbench_id"] == inst.workbench_id

      conn
      |> add_auth_headers(insert(:user))
      |> get("/v1/api/ai/devboxes/instances/#{inst.id}")
      |> json_response(403)
    end

    test "workbench readers can start an instance", %{conn: conn} do
      user = insert(:user)
      wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
      devbox = insert(:devbox, create_bindings: [%{user_id: user.id}])
      insert(:workbench_devbox, workbench: wb, devbox: devbox)

      inst =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/workbenches/#{wb.id}/devboxes/instances", %{devbox_id: devbox.id, model: "opus", name: "rest"})
        |> json_response(200)

      assert inst["status"] == "pending"
      assert inst["agent"] == "claude"
      assert inst["requested_model"] == "opus"
      assert inst["name"] == "rest"
      assert inst["user_id"] == user.id
    end

    test "a token scoped to workbench reads can't start one", %{conn: conn} do
      user = insert(:user)
      wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
      devbox = insert(:devbox, create_bindings: [%{user_id: user.id}])
      insert(:workbench_devbox, workbench: wb, devbox: devbox)
      token = insert(:access_token, user: user, scopes: [build(:scope, api: "workbench.read")])

      conn
      |> add_auth_headers(token)
      |> json_post("/v1/api/ai/workbenches/#{wb.id}/devboxes/instances", %{devbox_id: devbox.id})
      |> json_response(401)
      |> then(&assert &1["error"] =~ "scope")

      refute Console.Repo.get_by(Console.Schema.DevboxInstance, workbench_id: wb.id)
    end

    test "the owner can suspend, resume, keep awake and cancel an instance", %{conn: conn} do
      inst = owned_instance(status: :running)
      expect(Control.Test, :suspend_instance, fn %{id: id} ->
        assert id == inst.id
        :ok
      end)
      call = fn
        :post, path, %{} = body ->
          conn
          |> add_auth_headers(inst.user)
          |> json_post("/v1/api/ai/devboxes/instances/#{inst.id}#{path}", body)
          |> json_response(200)
        method, path, nil ->
          conn
          |> add_auth_headers(inst.user)
          |> dispatch(@endpoint, method, "/v1/api/ai/devboxes/instances/#{inst.id}#{path}")
          |> json_response(200)
      end

      assert call.(:post, "/suspend", nil)["id"] == inst.id

      Console.Repo.reload!(inst) |> Ecto.Changeset.change(%{status: :suspended}) |> Console.Repo.update!()
      assert call.(:post, "/resume", nil)["id"] == inst.id

      Console.Repo.reload!(inst) |> Ecto.Changeset.change(%{status: :running}) |> Console.Repo.update!()
      until = Timex.now() |> Timex.shift(hours: 1) |> DateTime.to_iso8601()
      assert call.(:post, "/keepawake", %{until: until})["keep_awake_until"]
      refute call.(:delete, "/keepawake", nil)["keep_awake_until"]

      assert call.(:post, "/cancel", nil)["status"] == "cancelled"
    end

    test "an admin can cancel a personal instance without seeing its contents", %{conn: conn} do
      inst = owned_instance(agent_billing: %{"agy" => %{"billing" => "api_key"}}, summary: "private", repositories: ["private/repo"])

      found =
        conn
        |> add_auth_headers(admin_user())
        |> post("/v1/api/ai/devboxes/instances/#{inst.id}/cancel")
        |> json_response(200)

      assert found == %{"id" => inst.id, "status" => "cancelled"}
      assert Console.Repo.reload!(inst).status == :cancelled
    end
  end

  describe "snapshots" do
    test "an instance's owner can snapshot it, and workbench readers list and fetch snapshots", %{conn: conn} do
      inst = owned_instance(status: :running)

      snap =
        conn
        |> add_auth_headers(inst.user)
        |> json_post("/v1/api/ai/devboxes/instances/#{inst.id}/snapshots", %{name: "snap"})
        |> json_response(200)
      assert snap["name"] == "snap"
      assert snap["status"] == "pending"
      assert snap["instance_id"] == inst.id

      %{"data" => [found]} =
        conn
        |> add_auth_headers(inst.user)
        |> get("/v1/api/ai/workbenches/#{inst.workbench_id}/devboxes/snapshots")
        |> json_response(200)
      assert found["id"] == snap["id"]

      found =
        conn
        |> add_auth_headers(inst.user)
        |> get("/v1/api/ai/devboxes/snapshots/#{snap["id"]}")
        |> json_response(200)
      assert found["id"] == snap["id"]

      conn
      |> add_auth_headers(insert(:user))
      |> get("/v1/api/ai/devboxes/snapshots/#{snap["id"]}")
      |> json_response(403)
    end
  end

  describe "threads" do
    test "the owner can start, list, fetch and prompt threads", %{conn: conn} do
      inst = owned_instance(status: :running)
      expect(Control.Test, :create_thread, fn _, _, %{prompt: [%{"type" => "text", "text" => "fix the bug"}]} ->
        {:ok, %{session_id: "sess-new"}}
      end)
      expect(Control.Test, :send_prompt, fn _, _, [%{"type" => "text", "text" => "and the test"}], [], opts ->
        assert opts[:prompt_id] == "client-prompt-1"
        :ok
      end)

      thread =
        conn
        |> add_auth_headers(inst.user)
        |> json_post("/v1/api/ai/devboxes/instances/#{inst.id}/threads", %{title: "bug", prompt: "fix the bug"})
        |> json_response(200)
      assert thread["session_id"] == "sess-new"
      assert thread["title"] == "bug"
      assert thread["status"] == "active"
      assert thread["kind"] == "thread"
      assert thread["cwd"] == "~"
      assert thread["instance_id"] == inst.id

      %{"data" => [found]} =
        conn
        |> add_auth_headers(inst.user)
        |> get("/v1/api/ai/devboxes/instances/#{inst.id}/threads")
        |> json_response(200)
      assert found["id"] == thread["id"]
      assert found["stage"]

      found =
        conn
        |> add_auth_headers(inst.user)
        |> get("/v1/api/ai/devboxes/threads/#{thread["id"]}")
        |> json_response(200)
      assert found["id"] == thread["id"]

      prompted =
        conn
        |> add_auth_headers(inst.user)
        |> json_post("/v1/api/ai/devboxes/threads/#{thread["id"]}/prompts", %{prompt: "and the test", prompt_id: "client-prompt-1"})
        |> json_response(200)
      assert prompted["id"] == thread["id"]
    end

    test "only the owner sees a personal instance's threads", %{conn: conn} do
      inst = owned_instance(agent_billing: %{"agy" => %{"billing" => "api_key"}})
      insert(:devbox_instance_session, instance: inst, user: inst.user)

      conn
      |> add_auth_headers(admin_user())
      |> get("/v1/api/ai/devboxes/instances/#{inst.id}/threads")
      |> json_response(401)
    end
  end

  defp owned_instance(attrs) do
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    insert(:devbox_instance, Keyword.merge(attrs, user: user, workbench: wb, devbox: insert(:devbox)))
  end
end
