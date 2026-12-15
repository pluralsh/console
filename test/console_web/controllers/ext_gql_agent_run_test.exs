defmodule ConsoleWeb.ExtGqlAgentRunTest do
  @moduledoc """
  An agent run's mcp server calls the console as the run's user through the external api, the only one reachable from
  remote clusters on a split horizon console.
  """
  use ConsoleWeb.ConnCase, async: false
  use Mimic

  setup :set_mimic_global

  describe "POST /ext/gql with an agent run's user token" do
    setup do
      user = insert(:user)
      runtime = insert(:agent_runtime, create_bindings: [%{user_id: user.id}])
      run = insert(:agent_run,
        runtime: runtime,
        flow: insert(:flow),
        user: user,
        repository: "https://github.com/pluralsh/console.git"
      )
      {:ok, token, _} = Console.Guardian.encode_and_sign(user, %{}, ttl: {4, :hour})
      {:ok, user: user, run: run, token: token}
    end

    test "it answers me", %{conn: conn, user: user, token: token} do
      %{"data" => %{"me" => me}} =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> post("/ext/gql", %{query: "query { me { id } }"})
        |> json_response(200)

      assert me["id"] == user.id
    end

    test "it updates the run's todos", %{conn: conn, run: run, token: token} do
      %{"data" => %{"updateAgentRunTodos" => found}} =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> post("/ext/gql", %{
          query: """
            mutation Update($id: ID!, $todos: [AgentTodoAttributes!]) {
              updateAgentRunTodos(id: $id, todos: $todos) { id todos { title } }
            }
          """,
          variables: %{"id" => run.id, "todos" => [%{"title" => "a todo", "description" => "d", "done" => false}]}
        })
        |> json_response(200)

      assert found["id"] == run.id
      assert hd(found["todos"])["title"] == "a todo"
    end

    test "it opens the run's pull request", %{conn: conn, run: run, token: token} do
      insert(:scm_connection, default: true)
      expect(Console.Deployments.Pr.Dispatcher, :pr, fn _, "a pr", "a body", _, "main", "plrl/ai/pr-test" ->
        {:ok, %{url: "https://github.com/pr/url", title: "a pr"}}
      end)

      %{"data" => %{"agentPullRequest" => pr}} =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> post("/ext/gql", %{
          query: """
            mutation Pr($runId: ID!, $attrs: AgentPullRequestAttributes!) {
              agentPullRequest(runId: $runId, attributes: $attrs) { id title }
            }
          """,
          variables: %{
            "runId" => run.id,
            "attrs" => %{"title" => "a pr", "body" => "a body", "base" => "main", "head" => "plrl/ai/pr-test"}
          }
        })
        |> json_response(200)

      assert pr["title"] == "a pr"
    end

    test "the user-only fields refuse a cluster's deploy token", %{conn: conn, run: run} do
      cluster = insert(:cluster)

      %{"errors" => [_ | _]} =
        conn
        |> put_req_header("authorization", "Token #{cluster.deploy_token}")
        |> post("/ext/gql", %{
          query: """
            mutation Pr($runId: ID!, $attrs: AgentPullRequestAttributes!) {
              agentPullRequest(runId: $runId, attributes: $attrs) { id }
            }
          """,
          variables: %{"runId" => run.id, "attrs" => %{"title" => "t", "body" => "b", "base" => "main", "head" => "h"}}
        })
        |> json_response(200)
    end
  end
end
