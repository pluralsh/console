defmodule ConsoleWeb.WorkbenchFilesControllerTest do
  use ConsoleWeb.ConnCase, async: true
  use Mimic
  alias Console.Devboxes.Credentials
  alias Console.PseudoFS
  alias Pseudofs.V1.StatResponse

  @content "hello"

  setup do
    stub(PseudoFS, :enabled?, fn -> true end)
    :ok
  end

  describe "console users" do
    test "readers can list, read, and download a file", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      other = insert(:workbench)
      wid = workbench.id

      expect(PseudoFS, :iterdir, fn ^wid, "/reports" ->
        {:ok, [%{path: "/reports/a.md", name: "a.md", kind: :file}]}
      end)
      expect(PseudoFS, :stat, 2, fn ^wid, "/reports/a.md" ->
        {:ok, %StatResponse{kind: :FILE, size: byte_size(@content)}}
      end)
      expect(PseudoFS, :read_text, fn ^wid, "/reports/a.md" -> {:ok, @content} end)
      expect(PseudoFS, :stream_file, fn ^wid, "/reports/a.md", 0, 5 -> {:ok, [@content]} end)

      conn = add_auth_headers(conn, user)

      listed =
        conn
        |> get("/ext/v1/workbenches/#{workbench.id}/files", %{"path" => "/workbench/reports"})
        |> json_response(200)

      assert listed["files"] == [%{"path" => "/workbench/reports/a.md", "name" => "a.md", "kind" => "file", "size" => nil, "modified_at" => nil}]

      body =
        conn
        |> get("/ext/v1/workbenches/#{workbench.id}/files/content", %{"path" => "/workbench/reports/a.md"})
        |> json_response(200)

      assert body["content"] == @content

      downloaded =
        conn
        |> get("/ext/v1/workbenches/#{workbench.id}/files/download", %{"path" => "/reports/a.md"})

      assert response(downloaded, 200) == @content

      forbidden =
        conn
        |> get("/ext/v1/workbenches/#{other.id}/files", %{"path" => "/"})

      assert response(forbidden, 403) =~ "forbidden"
    end

    test "readers cannot write", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])

      conn
      |> add_auth_headers(user)
      |> json_put("/ext/v1/workbenches/#{workbench.id}/files", %{path: "/notes/a.md", content: "hello"})
      |> response(403)
    end
  end

  describe "devbox tokens" do
    test "a workbench_files token can read its own workbench and write when the owner can", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      inst = insert(:devbox_instance, user: user, workbench: workbench)
      {:ok, token, _} = Credentials.console_token(inst)
      wid = workbench.id

      expect(PseudoFS, :iterdir, fn ^wid, "/" -> {:ok, []} end)
      expect(PseudoFS, :write_file, fn ^wid, "/notes/a.md", ["hello"] -> {:ok, 5} end)
      expect(PseudoFS, :stat, fn ^wid, "/notes/a.md" -> {:ok, %StatResponse{kind: :FILE, size: 5}} end)

      conn = put_req_header(conn, "authorization", "Bearer #{token}")

      listed =
        conn
        |> get("/ext/v1/workbenches/#{workbench.id}/files")
        |> json_response(200)

      assert listed["files"] == []

      written =
        conn
        |> json_put("/ext/v1/workbenches/#{workbench.id}/files", %{path: "/workbench/notes/a.md", content: "hello"})
        |> json_response(200)

      assert written["file"]["path"] == "/workbench/notes/a.md"

      other = insert(:workbench, write_bindings: [%{user_id: user.id}])
      denied = get(conn, "/ext/v1/workbenches/#{other.id}/files")
      assert response(denied, 403) =~ "own workbench"
    end

    test "a devbox can't delete the workbench root", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}], modes: %{filesystem: %{delete: true}})
      inst = insert(:devbox_instance, user: user, workbench: workbench)
      {:ok, token, _} = Credentials.console_token(inst)
      wid = workbench.id
      stub(PseudoFS, :stat, fn ^wid, _ -> {:ok, %StatResponse{kind: :DIRECTORY}} end)
      # pseudofs refuses the root itself
      stub(PseudoFS, :delete, fn ^wid, _ -> {:error, %GRPC.RPCError{status: 7, message: "operation is not permitted on the root directory"}} end)

      conn = put_req_header(conn, "authorization", "Bearer #{token}")

      for path <- ["/workbench", "/workbench/", "/workbench/notes/.."] do
        resp = delete(conn, "/ext/v1/workbenches/#{workbench.id}/files", %{"path" => path})
        assert response(resp, 400) =~ "cannot delete the root"
      end
    end

    test "a devbox's file changes follow the workbench's file action modes", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      inst = insert(:devbox_instance, user: user, workbench: workbench)
      {:ok, token, _} = Credentials.console_token(inst)
      reject(PseudoFS, :delete, 2)
      reject(PseudoFS, :write_file, 3)
      reject(PseudoFS, :mkdir, 3)
      reject(PseudoFS, :rename, 3)
      wid = workbench.id

      conn = put_req_header(conn, "authorization", "Bearer #{token}")

      resp = delete(conn, "/ext/v1/workbenches/#{wid}/files", %{"path" => "/workbench/notes/a.md"})
      assert response(resp, 403) =~ "file deletes are turned off"

      Console.Repo.update!(Ecto.Changeset.change(workbench) |> Ecto.Changeset.put_embed(:modes, %{filesystem: %{update: false}}))

      for resp <- [
        json_put(conn, "/ext/v1/workbenches/#{wid}/files", %{path: "/workbench/a.md", content: "x"}),
        post(conn, "/ext/v1/workbenches/#{wid}/files/directories", %{path: "/workbench/d"}),
        post(conn, "/ext/v1/workbenches/#{wid}/files/move", %{source: "/workbench/a.md", target: "/workbench/b.md"})
      ], do: assert response(resp, 403) =~ "file updates are turned off"
    end

    test "console users aren't restricted by file action modes", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}], modes: %{filesystem: %{update: false}})
      wid = workbench.id
      expect(PseudoFS, :stat, fn ^wid, "/notes/a.md" -> {:ok, %StatResponse{kind: :FILE, size: 1}} end)
      expect(PseudoFS, :delete, fn ^wid, "/notes/a.md" -> :ok end)

      conn
      |> add_auth_headers(user)
      |> delete("/ext/v1/workbenches/#{wid}/files", %{"path" => "/workbench/notes/a.md"})
      |> json_response(200)
    end

    test "a read-only binding cannot write", %{conn: conn} do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      inst = insert(:devbox_instance, user: user, workbench: workbench)
      {:ok, token, _} = Credentials.console_token(inst)

      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> json_put("/ext/v1/workbenches/#{workbench.id}/files", %{path: "/notes/a.md", content: "hello"})
      |> response(403)
    end

    test "workbench_mcp alone cannot call the file routes", %{conn: conn} do
      inst = insert(:devbox_instance, user: admin())
      {:ok, token, _} = Credentials.mint_ai_proxy_token(inst)

      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> get("/ext/v1/workbenches/#{inst.workbench_id}/files")
      |> response(401)
    end

    test "the token is not a console login", %{conn: conn} do
      inst = insert(:devbox_instance, user: admin())
      {:ok, token, _} = Credentials.console_token(inst)

      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> post("/gql", Jason.encode!(%{query: "query { me { id } }"}))
      |> json_response(200)
      |> case do
        %{"data" => %{"me" => nil}, "errors" => [%{"message" => "unauthenticated"}]} -> :ok
        resp -> flunk("devbox token authenticated /gql: #{inspect(resp)}")
      end

      build_conn()
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/gql", Jason.encode!(%{query: "query { me { id } }"}))
      |> json_response(200)
      |> case do
        %{"data" => %{"me" => nil}, "errors" => [%{"message" => "unauthenticated"}]} -> :ok
        resp -> flunk("devbox token authenticated /ext/gql: #{inspect(resp)}")
      end
    end
  end

  defp admin(), do: insert(:user, roles: %{admin: true})
end
