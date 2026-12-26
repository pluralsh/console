defmodule ConsoleWeb.ScopedAccessTokenTest do
  use ConsoleWeb.ConnCase, async: true

  @cluster """
    query Cluster($id: ID!) { cluster(id: $id) { id } }
  """

  @create_token """
    mutation { createAccessToken { id token } }
  """

  setup do
    user = insert(:user)
    cluster = insert(:cluster, read_bindings: [%{user_id: user.id}])
    other = insert(:cluster, read_bindings: [%{user_id: user.id}])
    token = insert(:access_token, user: user, scopes: [build(:scope, api: "cluster.read", identifier: cluster.id)])
    {:ok, user: user, cluster: cluster, other: other, token: token}
  end

  describe "graphql" do
    test "a scoped token only reaches what its scopes allow", %{conn: conn, cluster: cluster, other: other, token: token} do
      %{"data" => %{"cluster" => %{"id" => id}}} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: @cluster, variables: %{"id" => cluster.id}})
        |> json_response(200)

      assert id == cluster.id

      %{"errors" => [_ | _]} =
        build_conn()
        |> add_auth_headers(token)
        |> post("/gql", %{query: @cluster, variables: %{"id" => other.id}})
        |> json_response(200)
    end

    test "an unscoped token still reaches everything its user can", %{conn: conn, user: user, other: other} do
      token = insert(:access_token, user: user)

      %{"data" => %{"cluster" => %{"id" => id}}} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: @cluster, variables: %{"id" => other.id}})
        |> json_response(200)

      assert id == other.id
    end

    test "a scoped token can't mint another access token", %{conn: conn, user: user, token: token} do
      %{"errors" => [_ | _]} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: @create_token, variables: %{}})
        |> json_response(200)

      assert [_] = Console.Repo.all(Console.Schema.AccessToken.for_user(user.id))
    end

    test "an unscoped token can still mint access tokens", %{conn: conn, user: user} do
      token = insert(:access_token, user: user)

      %{"data" => %{"createAccessToken" => %{"id" => _}}} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: @create_token, variables: %{}})
        |> json_response(200)
    end
  end

  describe "service account tokens" do
    test "a scoped admin token can't mint a service account's token beyond its scopes", %{conn: conn} do
      admin = admin_user()
      sa = insert(:user, service_account: true)
      token = insert(:access_token, user: admin, scopes: [build(:scope, api: "cluster.read")])

      for {query, vars} <- [
        {"mutation Mint($id: ID!) { createServiceAccountToken(id: $id) { id } }", %{"id" => sa.id}},
        {"mutation Mint($id: ID!) { serviceAccountAccessToken(id: $id, attributes: {}) { id } }", %{"id" => sa.id}}
      ] do
        %{"errors" => [_ | _]} =
          conn
          |> add_auth_headers(token)
          |> post("/gql", %{query: query, variables: vars})
          |> json_response(200)
      end

      assert [] = Console.Repo.all(Console.Schema.AccessToken.for_user(sa.id))
    end

    test "an admin token scoped to user writes still can", %{conn: conn} do
      admin = admin_user()
      sa = insert(:user, service_account: true)
      token = insert(:access_token, user: admin, scopes: [build(:scope, api: "user.write")])

      %{"data" => %{"createServiceAccountToken" => %{"id" => _}}} =
        conn
        |> add_auth_headers(token)
        |> post("/gql", %{query: "mutation Mint($id: ID!) { createServiceAccountToken(id: $id) { id } }", variables: %{"id" => sa.id}})
        |> json_response(200)
    end
  end

  describe "freshness" do
    test "an access token's user loses admin once it's removed, not when the token lookup expires" do
      user = insert(:user, roles: %{admin: true})
      cluster = insert(:cluster)
      token = insert(:access_token, user: user)
      fetch = fn ->
        build_conn()
        |> add_auth_headers(token)
        |> post("/gql", %{query: @cluster, variables: %{"id" => cluster.id}})
        |> json_response(200)
      end

      assert %{"data" => %{"cluster" => %{"id" => _}}} = fetch.()

      Ecto.Changeset.change(user, %{roles: %{admin: false}}) |> Console.Repo.update!()
      # past the minute a login's user is reused for, while the token lookup is still cached
      Console.conf(:local_cache).delete({:login_user, user.id})

      assert %{"errors" => [_ | _]} = fetch.()
    end
  end

  describe "rest api" do
    test "a scoped token only reaches what its scopes allow", %{conn: conn, cluster: cluster, other: other, token: token} do
      %{"id" => id} =
        conn
        |> add_auth_headers(token)
        |> get("/v1/api/cd/clusters/#{cluster.id}")
        |> json_response(200)

      assert id == cluster.id

      %{"error" => "token scopes not satisfied"} =
        build_conn()
        |> add_auth_headers(token)
        |> get("/v1/api/cd/clusters/#{other.id}")
        |> json_response(401)
    end
  end
end
