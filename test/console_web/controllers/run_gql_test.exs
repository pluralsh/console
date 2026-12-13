defmodule ConsoleWeb.RunGqlTest do
  use ConsoleWeb.ConnCase, async: false
  alias Console.GraphQl.RunApi

  describe "POST /ext/run/gql" do
    test "it runs allowed operations as the user", %{conn: conn} do
      user = insert(:user)

      %{"data" => %{"me" => me}} =
        conn
        |> add_auth_headers(user)
        |> post("/ext/run/gql", %{query: "query { me { id email } }"})
        |> json_response(200)

      assert me["id"] == user.id
    end

    test "it also answers on a path with /gql appended, as the terraform provider builds from PLURAL_CONSOLE_URL", %{conn: conn} do
      user = insert(:user)

      %{"data" => %{"me" => me}} =
        conn
        |> add_auth_headers(user)
        |> post("/ext/run/gql/gql", %{query: "query { me { id } }"})
        |> json_response(200)

      assert me["id"] == user.id
    end

    test "it applies the user's own permissions", %{conn: conn} do
      user = insert(:user)
      run = insert(:agent_run)

      %{"data" => %{"agentRun" => nil}, "errors" => [_ | _]} =
        conn
        |> add_auth_headers(user)
        |> post("/ext/run/gql", %{query: "query Run($id: ID!) { agentRun(id: $id) { id } }", variables: %{"id" => run.id}})
        |> json_response(200)
    end

    test "it refuses root fields outside the allowlist, even nested in fragments", %{conn: conn} do
      user = admin_user()
      insert(:service)

      %{"errors" => [%{"message" => msg}]} = resp =
        conn
        |> add_auth_headers(user)
        |> post("/ext/run/gql", %{query: "query { me { id } serviceDeployments(first: 5) { edges { node { id } } } }"})
        |> json_response(200)

      refute resp["data"]
      assert msg =~ "serviceDeployments"

      %{"errors" => [%{"message" => msg}]} =
        conn
        |> add_auth_headers(user)
        |> post("/ext/run/gql", %{query: """
          query { ...Sneaky }
          fragment Sneaky on RootQueryType { ... on RootQueryType { users(first: 5) { edges { node { id } } } } }
        """})
        |> json_response(200)

      assert msg =~ "users"
    end

    test "it refuses introspection", %{conn: conn} do
      %{"errors" => [%{"message" => msg}]} =
        conn
        |> add_auth_headers(insert(:user))
        |> post("/ext/run/gql", %{query: "query { __schema { types { name } } }"})
        |> json_response(200)

      assert msg =~ "__schema"
    end

    test "it requires a user token", %{conn: conn} do
      resp =
        conn
        |> post("/ext/run/gql", %{query: "query { me { id } }"})
        |> json_response(200)

      assert %{"data" => %{"me" => nil}} = resp
    end
  end

  describe "allowed/0" do
    test "every allowed root field exists in the schema" do
      for {type, fields} <- RunApi.allowed(), field <- fields, field != "__typename" do
        root = Absinthe.Schema.lookup_type(Console.GraphQl, type)
        name = Absinthe.Adapter.LanguageConventions.to_internal_name(field, :field)
        assert Enum.any?(Map.values(root.fields), &(&1.name == name)), "#{type} #{field} isn't in the schema"
      end
    end
  end

  describe "url/0" do
    setup do
      url = Console.conf(:url)
      ext = Console.conf(:ext_url)
      on_exit(fn ->
        Application.put_env(:console, :url, url)
        Application.put_env(:console, :ext_url, ext)
      end)
    end

    test "a single host console keeps the main api" do
      Application.put_env(:console, :url, "https://console.example.com")
      Application.put_env(:console, :ext_url, "https://console.example.com")

      assert RunApi.url() == "https://console.example.com/gql"
    end

    test "a split horizon console points runs at the external host" do
      Application.put_env(:console, :url, "https://console.internal.example.com")
      Application.put_env(:console, :ext_url, "https://console.example.com")

      assert RunApi.url() == "https://console.example.com/ext/run/gql"
    end
  end
end
