defmodule ConsoleWeb.OpenAPI.AI.SentinelControllerTest do
  use ConsoleWeb.ConnCase, async: true
  alias Console.Schema.SentinelRun

  describe "#show/2" do
    test "returns the sentinel if user has project access", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      result =
        conn
        |> add_auth_headers(user)
        |> get("/v1/api/ai/sentinels/#{sentinel.id}")
        |> json_response(200)

      assert result["id"] == sentinel.id
      assert result["name"] == sentinel.name
    end

    test "returns the sentinel for admin users", %{conn: conn} do
      sentinel = insert(:sentinel)

      result =
        conn
        |> add_auth_headers(admin_user())
        |> get("/v1/api/ai/sentinels/#{sentinel.id}")
        |> json_response(200)

      assert result["id"] == sentinel.id
    end

    test "it 403s if user does not have project access", %{conn: conn} do
      user = insert(:user)
      sentinel = insert(:sentinel)

      conn
      |> add_auth_headers(user)
      |> get("/v1/api/ai/sentinels/#{sentinel.id}")
      |> json_response(403)
    end
  end

  describe "#show_by_name/2" do
    test "returns the sentinel by name", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, name: "named-sentinel")

      result =
        conn
        |> add_auth_headers(user)
        |> get("/v1/api/ai/sentinels/name?name=named-sentinel")
        |> json_response(200)

      assert result["id"] == sentinel.id
    end

    test "returns the sentinel by name for admin users", %{conn: conn} do
      sentinel = insert(:sentinel, name: "admin-named-sentinel")

      result =
        conn
        |> add_auth_headers(admin_user())
        |> get("/v1/api/ai/sentinels/name?name=admin-named-sentinel")
        |> json_response(200)

      assert result["id"] == sentinel.id
    end

    test "403s if user does not have access", %{conn: conn} do
      user = insert(:user)
      insert(:sentinel, name: "forbidden-named-sentinel")

      conn
      |> add_auth_headers(user)
      |> get("/v1/api/ai/sentinels/name?name=forbidden-named-sentinel")
      |> json_response(403)
    end
  end

  describe "#index/2" do
    test "returns the list of sentinels user has access to", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinels = insert_list(3, :sentinel, project: project)
      insert_list(2, :sentinel)

      %{"data" => results} =
        conn
        |> add_auth_headers(user)
        |> get("/v1/api/ai/sentinels")
        |> json_response(200)

      assert ids_equal(results, sentinels)
    end

    test "filters by status", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      pending_sentinel = insert(:sentinel, project: project, status: :pending)
      insert(:sentinel, project: project, status: :success)

      %{"data" => results} =
        conn
        |> add_auth_headers(user)
        |> get("/v1/api/ai/sentinels?status=pending")
        |> json_response(200)

      assert length(results) == 1
      assert hd(results)["id"] == pending_sentinel.id
    end

    test "searches by name with q parameter", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      matching = insert(:sentinel, name: "matching-sentinel", project: project)
      insert(:sentinel, name: "other-sentinel", project: project)

      %{"data" => results} =
        conn
        |> add_auth_headers(user)
        |> get("/v1/api/ai/sentinels?q=matching")
        |> json_response(200)

      assert length(results) == 1
      assert hd(results)["id"] == matching.id
    end

    test "supports pagination", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      insert_list(5, :sentinel, project: project)

      %{"data" => results} =
        conn
        |> add_auth_headers(user)
        |> get("/v1/api/ai/sentinels?page=1&per_page=2")
        |> json_response(200)

      assert length(results) == 2
    end

    test "admin users can see all sentinels", %{conn: conn} do
      sentinels = insert_list(3, :sentinel)

      %{"data" => results} =
        conn
        |> add_auth_headers(admin_user())
        |> get("/v1/api/ai/sentinels")
        |> json_response(200)

      assert ids_equal(results, sentinels)
    end
  end

  describe "#trigger/2" do
    test "triggers a sentinel run", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      result =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{})
        |> json_response(200)

      assert result["id"]
      assert result["status"] == "pending"
      assert result["sentinel_id"] == sentinel.id
    end

    test "sentinel.read scoped tokens can trigger a sentinel run", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)
      token = insert(:access_token, user: user, scopes: [build(:scope, api: "sentinel.read")])

      result =
        conn
        |> add_auth_headers(token)
        |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{})
        |> json_response(200)

      assert result["sentinel_id"] == sentinel.id
      assert result["status"] == "pending"
    end

    test "admin users can trigger sentinels", %{conn: conn} do
      sentinel = insert(:sentinel)

      result =
        conn
        |> add_auth_headers(admin_user())
        |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{})
        |> json_response(200)

      assert result["id"]
      assert result["status"] == "pending"
    end

    test "triggers a sentinel by name reference", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, name: "named-sentinel")

      result =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/sentinels/name:named-sentinel/trigger", %{})
        |> json_response(200)

      assert result["sentinel_id"] == sentinel.id
    end

    test "project readers can trigger a sentinel by name", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, name: "readable-named-sentinel")

      result =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/sentinels/name:readable-named-sentinel/trigger", %{})
        |> json_response(200)

      assert result["sentinel_id"] == sentinel.id
      assert result["status"] == "pending"
    end

    test "project readers can trigger sentinels", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      result =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{})
        |> json_response(200)

      assert result["id"]
      assert result["status"] == "pending"
      assert result["sentinel_id"] == sentinel.id
    end

    test "users without sentinel read access cannot trigger sentinels", %{conn: conn} do
      user = insert(:user)
      sentinel = insert(:sentinel)

      conn
      |> add_auth_headers(user)
      |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{})
      |> json_response(403)
    end

    test "it applies tag overrides that narrow the run from the request body", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, checks: [
        %{
          type: :integration_test,
          name: "test",
          configuration: %{
            integration_test: %{
              format: :junit,
              job: %{namespace: "test"},
              tags: %{"tier" => "dev"},
              distro: :eks
            }
          }
        }
      ])

      result =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{
          tags: %{"tier" => "dev", "region" => "us"}
        })
        |> json_response(200)

      run = Console.Repo.get!(SentinelRun, result["id"])
      [check] = run.checks
      assert check.configuration.integration_test.tags == %{"tier" => "dev", "region" => "us"}
    end

    test "it rejects a tag override that would retarget the run as a validation error", %{conn: conn} do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, checks: [
        %{
          type: :integration_test,
          name: "test",
          configuration: %{
            integration_test: %{format: :junit, job: %{namespace: "test"}, tags: %{"tier" => "dev"}, distro: :eks}
          }
        }
      ])

      %{"error" => error} =
        conn
        |> add_auth_headers(user)
        |> json_post("/v1/api/ai/sentinels/#{sentinel.id}/trigger", %{tags: %{"tier" => "staging"}})
        |> json_response(422)

      assert inspect(error) =~ "tier=staging"
      assert Console.Repo.aggregate(SentinelRun, :count) == 0
    end
  end
end
