defmodule ConsoleWeb.GqlTest do
  use ConsoleWeb.ConnCase, async: true
  use Mimic

  @document """
    query {
      serviceDeployments(first: 5) {
        edges {
          node {
            id
          }
        }
      }
    }
  """

  describe "POST /gql" do
    # the console's upload link sends each file as its own part and puts the part's name where the file was,
    # including inside lists
    @tag :tmp_dir
    test "it takes uploads in a list by their part names", %{conn: conn, tmp_dir: dir} do
      user = insert(:user)
      wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
      inst = insert(:devbox_instance, user: user, workbench: wb, devbox: insert(:devbox))
      thread = insert(:devbox_instance_session, instance: inst, user: user)
      path = Path.join(dir, "notes.txt")
      File.write!(path, "hello")
      expect(Console.Devboxes.Control.Test, :send_prompt, fn _, _, _, [att], _ ->
        assert att == %{name: "notes.txt", mime_type: "text/plain", data: "hello"}
        :ok
      end)

      %{"data" => %{"promptDevboxThread" => %{"id" => id}}} =
        conn
        |> add_auth_headers(user)
        |> post("/gql", %{
          "query" => """
            mutation Prompt($id: ID!, $prompt: String, $attachments: [Upload]) {
              promptDevboxThread(id: $id, prompt: $prompt, attachments: $attachments) { id }
            }
          """,
          "variables" => Jason.encode!(%{"id" => thread.id, "prompt" => "see", "attachments" => ["upload0"]}),
          "upload0" => %Plug.Upload{path: path, filename: "notes.txt", content_type: "text/plain"}
        })
        |> json_response(200)

      assert id == thread.id
    end

    test "It can process graphql documents", %{conn: conn} do
      user = admin_user()
      services = insert_list(3, :service)

      %{"data" => %{"serviceDeployments" => found}} =
        conn
        |> add_auth_headers(user)
        |> post("/gql", %{query: @document, variables: %{}})
        |> json_response(200)

      assert from_connection(found)
             |> ids_equal(services)
    end

    test "it can handle access tokens", %{conn: conn} do
      user = admin_user()
      token = insert(:access_token, user: user)
      services = insert_list(3, :service)

      %{"data" => %{"serviceDeployments" => found}} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: @document, variables: %{}})
        |> json_response(200)

      assert from_connection(found)
             |> ids_equal(services)
    end

    test "it can correctly authorize bootstrap tokens", %{conn: conn} do
      user = insert(:user)
      token = insert(:bootstrap_token, user: user)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      expect(Console.Features, :available?, fn :cd -> true end)

      %{"data" => %{"createCluster" => result}} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: """
        mutation Create($name: String!) {
          createCluster(attributes: {name: $name}) {
            id
            handle
            deployToken
            project { id }
          }
        }
        """, variables: %{"name" => "edge-1"}})
        |> json_response(200)

      assert result["project"]["id"] == token.project_id

      %{"errors" => [_ | _]} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: """
        mutation Delete($id: ID!) {
          deleteCluster(id: $id) {
            id
          }
        }
        """, variables: %{"id" => result["id"]}})
        |> json_response(200)
    end
  end

  describe "POST /ext/gql" do
    test "it can serve deploy operator facing gql endpoints", %{conn: conn} do
      cluster = insert(:cluster)

      %{"data" => %{"clusterServices" => []}} =
        conn
        |> add_auth_headers(cluster)
        |> post("/ext/gql", %{query: "query { clusterServices { id } }", variables: %{}})
        |> json_response(200)
    end
  end
end
