defmodule Console.GraphQl.Deployments.WorkbenchQueriesTest do
  use Console.DataCase, async: true
  use Mimic
  alias CloudQuery.Client
  alias Toolquery.ToolQuery.Stub
  alias Toolquery.{
    MetricPoint,
    MetricsQueryOutput,
    MetricSample,
    MetricSeries,
    MetricsSeriesOutput,
    TraceSpan,
    TracesQueryOutput
  }

  describe "workbenches" do
    test "it can fetch workbenches" do
      workbenches = insert_list(3, :workbench)

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal(workbenches)
    end

    test "it can search" do
      workbench = insert(:workbench, name: "my-workbench")
      insert(:workbench, name: "other")

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5, q: "my-workbench") {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal([workbench])
    end

    test "it can rank favorites first" do
      a = insert(:workbench, name: "a")
      b = insert(:workbench, name: "b")
      c = insert(:workbench, name: "c")

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query Workbenches($ids: [ID]) {
          workbenches(first: 5, sort: FAVORITED, favoriteIds: $ids) {
            edges { node { id } }
          }
        }
      """, %{"ids" => [c.id]}, %{current_user: admin_user()})

      assert Enum.map(from_connection(found), & &1["id"]) == [c.id, a.id, b.id]

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5, sort: NAME, direction: DESC) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert Enum.map(from_connection(found), & &1["id"]) == [c.id, b.id, a.id]
    end

    test "it can respect rbac" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbenches = insert_list(2, :workbench, project: project)
      insert_list(3, :workbench)

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal(workbenches)
    end

    test "users with direct read bindings on a workbench can see it without project access" do
      user = insert(:user)
      visible = insert(:workbench, read_bindings: [%{user_id: user.id}])
      insert_list(2, :workbench)

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal([visible])
    end

    test "users with direct write bindings on a workbench can see it without project access" do
      user = insert(:user)
      visible = insert(:workbench, write_bindings: [%{user_id: user.id}])
      insert_list(2, :workbench)

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal([visible])
    end

    test "users in a group bound to a workbench can see it without project access" do
      user = insert(:user)
      group = insert(:group)
      insert(:group_member, group: group, user: user)
      visible = insert(:workbench, read_bindings: [%{group_id: group.id}])
      insert_list(2, :workbench)

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query {
          workbenches(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal([visible])
    end

    test "it can filter by projectId" do
      project_a = insert(:project)
      project_b = insert(:project)
      workbenches_a = insert_list(2, :workbench, project: project_a)
      insert_list(2, :workbench, project: project_b)

      {:ok, %{data: %{"workbenches" => found}}} = run_query("""
        query Workbenches($projectId: ID!) {
          workbenches(first: 5, projectId: $projectId) {
            edges { node { id } }
          }
        }
      """, %{"projectId" => project_a.id}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal(workbenches_a)
    end
  end

  describe "workbench" do
    test "it can fetch a workbench" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            name
            description
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert found["name"] == workbench.name
      assert found["description"] == workbench.description
    end

    test "it can fetch by name" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($name: String!) {
          workbench(name: $name) {
            id
            name
            description
          }
        }
      """, %{"name" => workbench.name}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert found["name"] == workbench.name
    end

    test "it can fetch workbench with configuration" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            configuration {
              infrastructure { services stacks kubernetes }
              coding { mode repositories }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      # configuration may be nil or have nested structure
      assert found["configuration"] == nil or is_map(found["configuration"])
    end

    test "it can fetch workbench tools" do
      workbench = insert(:workbench)
      tool1 = insert(:workbench_tool, project: workbench.project, name: "tool_one")
      tool2 = insert(:workbench_tool, project: workbench.project, name: "tool_two")
      insert(:workbench_tool_association, workbench: workbench, tool: tool1)
      insert(:workbench_tool_association, workbench: workbench, tool: tool2)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            tools {
              id
              name
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert length(found["tools"]) == 2
      assert ids_equal(found["tools"], [tool1, tool2])
    end

    test "workbench readers never see a tool's secret http header values" do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      # a tool in a project the reader has nothing to do with, and a header stored before headers could be marked secret
      tool = insert(:workbench_tool, project: insert(:project), configuration: %{http: %{
        url: "https://example.com",
        method: :get,
        input_schema: %{"type" => "object"},
        headers: [
          %{name: "Authorization", value: "Bearer key"},
          %{name: "X-Legacy", value: "legacy-key", secret: nil},
          %{name: "Accept", value: "application/json", secret: false}
        ]
      }})
      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            tools { configuration { http { headers { name value secret } } } }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: user})

      assert [%{"configuration" => %{"http" => %{"headers" => headers}}}] = found["tools"]
      assert headers == [
        %{"name" => "Authorization", "value" => "*****", "secret" => true},
        %{"name" => "X-Legacy", "value" => "*****", "secret" => true},
        %{"name" => "Accept", "value" => "application/json", "secret" => false}
      ]
    end

    test "it returns the configured Docker registry URL" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "ghcr",
          tool: :docker,
          configuration: %{docker: %{url: "ghcr.io", provider: :basic}}
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(
          """
          query Workbench($id: ID!) {
            workbench(id: $id) {
              tools {
                id
                configuration {
                  docker {
                    url
                  }
                }
              }
            }
          }
          """,
          %{"id" => workbench.id},
          %{current_user: admin_user()}
        )

      assert [found_tool] = found["tools"]
      assert found_tool["id"] == tool.id
      assert found_tool["configuration"]["docker"]["url"] == "ghcr.io"
    end

    test "it can fetch workbench crons" do
      workbench = insert(:workbench)
      cron1 = insert(:workbench_cron, workbench: workbench, crontab: "*/5 * * * *", prompt: "run 1")
      cron2 = insert(:workbench_cron, workbench: workbench, crontab: "0 * * * *", prompt: "run 2")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            crons(first: 5) {
              edges {
                node {
                  id
                  crontab
                  prompt
                  nextRunAt
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["crons"])
      assert ids_equal(nodes, [cron1, cron2])
      assert Enum.any?(nodes, & &1["crontab"] == "*/5 * * * *" and &1["prompt"] == "run 1")
    end

    test "it can fetch workbench prompts" do
      workbench = insert(:workbench)
      p1 = insert(:workbench_prompt, workbench: workbench, prompt: "first")
      p2 = insert(:workbench_prompt, workbench: workbench, prompt: "second", category: "Jobs")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            prompts(first: 5) {
              edges {
                node {
                  id
                  prompt
                  category
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["prompts"])
      assert ids_equal(nodes, [p1, p2])
      assert Enum.any?(nodes, & &1["prompt"] == "first" and &1["category"] == "Default")
      assert Enum.any?(nodes, & &1["prompt"] == "second" and &1["category"] == "Jobs")
    end

    test "it can fetch a workbench prompt by id" do
      workbench = insert(:workbench)
      prompt = insert(:workbench_prompt, workbench: workbench, prompt: "first", category: "Jobs")

      {:ok, %{data: %{"workbenchPrompt" => found}}} = run_query("""
        query WorkbenchPrompt($id: ID!) {
          workbenchPrompt(id: $id) {
            id
            prompt
            category
            workbench {
              id
            }
          }
        }
      """, %{"id" => prompt.id}, %{current_user: admin_user()})

      assert found["id"] == prompt.id
      assert found["prompt"] == "first"
      assert found["category"] == "Jobs"
      assert found["workbench"]["id"] == workbench.id
    end

    test "it can fetch workbench skills" do
      workbench = insert(:workbench)
      s1 = insert(:workbench_skill, workbench: workbench, name: "skill-one", description: "first", contents: "echo one")
      s2 = insert(:workbench_skill, workbench: workbench, name: "skill-two", description: "second", contents: "echo two")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            workbenchSkills(first: 5) {
              edges {
                node {
                  id
                  name
                  description
                  contents
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["workbenchSkills"])
      assert ids_equal(nodes, [s1, s2])
      assert Enum.any?(nodes, & &1["name"] == "skill-one" and &1["description"] == "first" and &1["contents"] == "echo one")
      assert Enum.any?(nodes, & &1["name"] == "skill-two" and &1["description"] == "second" and &1["contents"] == "echo two")
    end

    test "it can fetch workbench knowledge" do
      workbench = insert(:workbench)
      k1 = insert(:workbench_knowledge, workbench: workbench, name: "kb-one", description: "first", knowledge: "note one", labels: ["a"])
      k2 = insert(:workbench_knowledge, workbench: workbench, name: "kb-two", description: "second", knowledge: "note two", labels: ["b"])

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            workbenchKnowledge(first: 5) {
              edges {
                node {
                  id
                  name
                  description
                  knowledge
                  labels
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["workbenchKnowledge"])
      assert ids_equal(nodes, [k1, k2])
      assert Enum.any?(nodes, & &1["name"] == "kb-one" and &1["description"] == "first" and &1["knowledge"] == "note one" and &1["labels"] == ["a"])
      assert Enum.any?(nodes, & &1["name"] == "kb-two" and &1["description"] == "second" and &1["knowledge"] == "note two" and &1["labels"] == ["b"])
    end

    test "it returns null eval when no eval is configured" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            eval { id }
            evalResults(first: 5) {
              edges { node { id } }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert found["eval"] == nil
      assert from_connection(found["evalResults"]) == []
    end

    test "it can sideload eval and paginate eval results on the workbench" do
      workbench = insert(:workbench)
      eval = insert(:workbench_eval, workbench: workbench, conclusion_rules: "c-rules", prompt_rules: "p-rules")
      jobs = insert_list(5, :workbench_job, workbench: workbench)

      for job <- jobs do
        insert(:workbench_eval_result, workbench_eval: eval, workbench_job: job, grade: 8)
      end

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            eval {
              id
              conclusionRules
              promptRules
            }
            evalResults(first: 2) {
              edges {
                node {
                  id
                  grade
                  feedback { summary }
                  workbenchJob { id }
                }
              }
              pageInfo { hasNextPage endCursor }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      ev = found["eval"]
      assert ev["id"] == eval.id
      assert ev["conclusionRules"] == "c-rules"
      assert ev["promptRules"] == "p-rules"

      conn = found["evalResults"]
      assert length(from_connection(conn)) == 2
      assert conn["pageInfo"]["hasNextPage"] == true

      {:ok, %{data: %{"workbench" => page2}}} = run_query("""
        query Workbench($id: ID!, $after: String!) {
          workbench(id: $id) {
            evalResults(first: 10, after: $after) {
              edges { node { id } }
              pageInfo { hasNextPage }
            }
          }
        }
      """, %{"id" => workbench.id, "after" => conn["pageInfo"]["endCursor"]}, %{current_user: admin_user()})

      assert length(from_connection(page2["evalResults"])) == 3
      assert page2["evalResults"]["pageInfo"]["hasNextPage"] == false
    end

    test "it can fetch workbench webhooks" do
      workbench = insert(:workbench)
      webhook1 = insert(:workbench_webhook, workbench: workbench, name: "wh-one")
      webhook2 = insert(:workbench_webhook, workbench: workbench, name: "wh-two")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            webhooks(first: 5) {
              edges {
                node {
                  id
                  name
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["webhooks"])
      assert ids_equal(nodes, [webhook1, webhook2])
    end

    test "it can fetch workbench webhooks with issue webhook association" do
      workbench = insert(:workbench)
      issue_wh = insert(:issue_webhook, name: "linear-issues")
      wb_webhook = insert(:workbench_webhook, workbench: workbench, name: "wh-issue", issue_webhook: issue_wh)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            webhooks(first: 5) {
              edges {
                node {
                  id
                  name
                  issueWebhook { id name }
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["webhooks"])
      assert length(nodes) == 1
      node = hd(nodes)
      assert node["id"] == wb_webhook.id
      assert node["name"] == "wh-issue"
      assert node["issueWebhook"]["id"] == issue_wh.id
      assert node["issueWebhook"]["name"] == "linear-issues"
    end

    test "it can fetch workbench chatbots" do
      workbench = insert(:workbench)
      conn = insert(:chat_connection)

      bot1 =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          channel: "C-wb-one-#{System.unique_integer([:positive])}"
        )

      bot2 =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          channel: "C-wb-two-#{System.unique_integer([:positive])}"
        )

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            chatbots(first: 5) {
              edges {
                node {
                  id
                  channel
                  chatConnection { id }
                }
              }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      nodes = from_connection(found["chatbots"])
      assert ids_equal(nodes, [bot1, bot2])
      assert Enum.all?(nodes, &(&1["chatConnection"]["id"] == conn.id))
    end

    test "it can fetch workbench runs" do
      workbench = insert(:workbench)
      runs = insert_list(3, :workbench_job, workbench: workbench)
      insert_list(2, :workbench_job)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            runs(first: 5) {
              edges { node { id status } }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert from_connection(found["runs"])
             |> ids_equal(runs)
    end

    test "it can filter workbench runs by status and pull request state" do
      workbench = insert(:workbench)
      open_failed = insert(:workbench_job, workbench: workbench, status: :failed)
      insert(:pull_request, workbench_job: open_failed, status: :open)
      insert(:pull_request, workbench_job: open_failed, status: :closed)
      merged = insert(:workbench_job, workbench: workbench, status: :successful)
      insert(:pull_request, workbench_job: merged, status: :merged)
      no_pr = insert(:workbench_job, workbench: workbench, status: :running)
      insert(:workbench_job, status: :failed)

      query = """
        query Workbench($id: ID!, $statuses: [WorkbenchJobStatus], $prStates: [WorkbenchJobPrState]) {
          workbench(id: $id) {
            runs(first: 10, statuses: $statuses, prStates: $prStates) {
              edges { node { id } }
            }
          }
        }
      """

      for {vars, expected} <- [
        {%{"statuses" => ["FAILED", "RUNNING"]}, [open_failed, no_pr]},
        {%{"prStates" => ["CLOSED"]}, [open_failed]},
        {%{"prStates" => ["MERGED", "NONE"]}, [merged, no_pr]},
        {%{"prStates" => ["NONE"], "statuses" => ["FAILED"]}, []},
        {%{"statuses" => []}, []}
      ] do
        {:ok, %{data: %{"workbench" => found}}} =
          run_query(query, Map.put(vars, "id", workbench.id), %{current_user: admin_user()})

        assert from_connection(found["runs"])
               |> ids_equal(expected)
      end
    end

    test "it can filter workbench runs by who ran them" do
      workbench = insert(:workbench)
      alice = insert(:user, name: "Alice")
      bob = insert(:user, name: "Bob")

      alice_failed = insert(:workbench_job, workbench: workbench, user: alice, status: :failed)
      insert(:pull_request, workbench_job: alice_failed, status: :open)
      alice_merged = insert(:workbench_job, workbench: workbench, user: alice, status: :successful)
      insert(:pull_request, workbench_job: alice_merged, status: :merged)
      bob_running = insert(:workbench_job, workbench: workbench, user: bob, status: :running)
      insert(:workbench_job, user: alice, status: :failed)

      query = """
        query Workbench($id: ID!, $userIds: [ID], $statuses: [WorkbenchJobStatus], $prStates: [WorkbenchJobPrState]) {
          workbench(id: $id) {
            runs(first: 10, userIds: $userIds, statuses: $statuses, prStates: $prStates) {
              edges { node { id } }
            }
          }
        }
      """

      for {vars, expected} <- [
        {%{"userIds" => [alice.id]}, [alice_failed, alice_merged]},
        {%{"userIds" => [bob.id], "statuses" => ["RUNNING"]}, [bob_running]},
        {%{"userIds" => [alice.id], "prStates" => ["MERGED"]}, [alice_merged]},
        {%{"userIds" => [alice.id], "statuses" => ["FAILED"], "prStates" => ["OPEN"]}, [alice_failed]},
        {%{"userIds" => [bob.id], "prStates" => ["MERGED"]}, []},
        {%{"userIds" => []}, []}
      ] do
        {:ok, %{data: %{"workbench" => found}}} =
          run_query(query, Map.put(vars, "id", workbench.id), %{current_user: admin_user()})

        assert from_connection(found["runs"])
               |> ids_equal(expected)
      end
    end

    test "it can sort workbench runs by creation date" do
      workbench = insert(:workbench)
      older = insert(:workbench_job, workbench: workbench, inserted_at: Timex.now() |> Timex.shift(days: -1))
      newer = insert(:workbench_job, workbench: workbench)

      query = """
        query Workbench($id: ID!, $direction: SortDirection) {
          workbench(id: $id) {
            runs(first: 10, direction: $direction) {
              edges { node { id } }
            }
          }
        }
      """

      for {direction, expected} <- [{nil, [newer, older]}, {"ASC", [older, newer]}] do
        {:ok, %{data: %{"workbench" => found}}} =
          run_query(query, %{"id" => workbench.id, "direction" => direction}, %{current_user: admin_user()})

        assert from_connection(found["runs"])
               |> Enum.map(& &1["id"]) == Enum.map(expected, & &1.id)
      end
    end

    test "it can fetch workbench run counts" do
      workbench = insert(:workbench)
      failed = insert(:workbench_job, workbench: workbench, status: :failed)
      insert(:pull_request, workbench_job: failed, status: :open)
      insert(:pull_request, workbench_job: failed, status: :open)
      insert(:pull_request, workbench_job: failed, status: :merged)
      insert(:workbench_job, workbench: workbench, status: :failed)
      insert(:workbench_job, workbench: workbench, status: :successful)
      insert(:workbench_job, status: :running)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            runCounts {
              statuses { status count }
              pullRequests { state count }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert Enum.sort_by(found["runCounts"]["statuses"], & &1["status"]) == [
        %{"status" => "FAILED", "count" => 2},
        %{"status" => "SUCCESSFUL", "count" => 1}
      ]

      assert Enum.sort_by(found["runCounts"]["pullRequests"], & &1["state"]) == [
        %{"state" => "MERGED", "count" => 1},
        %{"state" => "NONE", "count" => 2},
        %{"state" => "OPEN", "count" => 1}
      ]
    end

    test "it can filter workbench run counts by search and pr state" do
      workbench = insert(:workbench)
      with_pr = insert(:workbench_job, workbench: workbench, status: :failed, prompt: "fix the Scraper")
      insert(:pull_request, workbench_job: with_pr, status: :open)
      insert(:workbench_job, workbench: workbench, status: :successful, prompt: "scraper is slow")
      other = insert(:workbench_job, workbench: workbench, status: :failed, prompt: "something else")
      insert(:pull_request, workbench_job: other, status: :open)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!, $q: String, $prStates: [WorkbenchJobPrState]) {
          workbench(id: $id) {
            runCounts(q: $q, prStates: $prStates) {
              statuses { status count }
            }
          }
        }
      """, %{"id" => workbench.id, "q" => "scraper", "prStates" => ["OPEN"]}, %{current_user: admin_user()})

      assert found["runCounts"]["statuses"] == [%{"status" => "FAILED", "count" => 1}]
    end

    test "it filters status counts by user" do
      workbench = insert(:workbench)
      alice = insert(:user, name: "Alice")
      bob = insert(:user, name: "Bob")
      outsider = insert(:user, name: "Cara")

      alice_failed = insert(:workbench_job, workbench: workbench, user: alice, status: :failed)
      insert(:pull_request, workbench_job: alice_failed, status: :open)
      insert(:workbench_job, workbench: workbench, user: alice, status: :successful)
      bob_job = insert(:workbench_job, workbench: workbench, user: bob, status: :running)
      insert(:pull_request, workbench_job: bob_job, status: :merged)
      insert(:workbench_job, user: outsider, status: :failed)

      query = """
        query Workbench($id: ID!, $userIds: [ID]) {
          workbench(id: $id) {
            runCounts(userIds: $userIds) {
              statuses { status count }
              pullRequests { state count }
            }
          }
        }
      """

      {:ok, %{data: %{"workbench" => filtered}}} =
        run_query(query, %{"id" => workbench.id, "userIds" => [alice.id]}, %{current_user: admin_user()})

      assert Enum.sort_by(filtered["runCounts"]["statuses"], & &1["status"]) == [
        %{"status" => "FAILED", "count" => 1},
        %{"status" => "SUCCESSFUL", "count" => 1}
      ]

      assert Enum.sort_by(filtered["runCounts"]["pullRequests"], & &1["state"]) == [
        %{"state" => "MERGED", "count" => 1},
        %{"state" => "NONE", "count" => 1},
        %{"state" => "OPEN", "count" => 1}
      ]

      {:ok, %{data: %{"workbench" => empty}}} =
        run_query(query, %{"id" => workbench.id, "userIds" => []}, %{current_user: admin_user()})

      assert empty["runCounts"]["statuses"] == []
    end

    test "it can filter workbench runs and counts to a creation window" do
      workbench = insert(:workbench)
      recent = insert(:workbench_job, workbench: workbench, status: :running)
      insert(:workbench_job,
        workbench: workbench,
        status: :failed,
        inserted_at: Timex.now() |> Timex.shift(days: -8)
      )
      since = Timex.now() |> Timex.shift(days: -7) |> DateTime.to_iso8601()

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!, $insertedAfter: DateTime) {
          workbench(id: $id) {
            runs(first: 10, insertedAfter: $insertedAfter) {
              edges { node { id } }
            }
            runCounts(insertedAfter: $insertedAfter) {
              statuses { status count }
            }
          }
        }
      """, %{"id" => workbench.id, "insertedAfter" => since}, %{current_user: admin_user()})

      assert from_connection(found["runs"]) |> ids_equal([recent])
      assert found["runCounts"]["statuses"] == [%{"status" => "RUNNING", "count" => 1}]
    end

    test "it can search workbench runs by prompt" do
      workbench = insert(:workbench)
      match = insert(:workbench_job, workbench: workbench, status: :running, prompt: "fix the Scraper")
      insert(:workbench_job, workbench: workbench, status: :successful, prompt: "scraper is slow")
      insert(:workbench_job, workbench: workbench, status: :running, prompt: "something else")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!, $q: String, $statuses: [WorkbenchJobStatus]) {
          workbench(id: $id) {
            runs(first: 10, q: $q, statuses: $statuses) {
              edges { node { id } }
            }
          }
        }
      """, %{"id" => workbench.id, "q" => "scraper", "statuses" => ["RUNNING"]}, %{current_user: admin_user()})

      assert from_connection(found["runs"]) |> Enum.map(& &1["id"]) == [match.id]
    end

    test "it can fetch workbench alerts" do
      workbench = insert(:workbench)
      alerts = insert_list(3, :alert, workbench: workbench, project: workbench.project)
      insert_list(2, :alert, project: workbench.project)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            alerts(first: 5) {
              edges { node { id title state } }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert from_connection(found["alerts"])
             |> ids_equal(alerts)
    end

    test "it can search workbench alerts by title, alertname tag or message" do
      workbench = insert(:workbench)
      by_title   = insert(:alert, workbench: workbench, title: "HighCpuUsage firing")
      by_message = insert(:alert, workbench: workbench, message: "disk is nearly full")
      by_tag     = insert(:alert, workbench: workbench, title: "Alertmanager Alert")
      insert(:tag, alert: by_tag, name: "alertname", value: "PodCrashLooping")
      other = insert(:alert, workbench: workbench, title: "unrelated")
      insert(:tag, alert: other, name: "severity", value: "crashloop")
      insert(:alert, project: workbench.project, title: "HighCpuUsage elsewhere")
      # invalid UTF-8 can't fail the search, and its readable part still matches
      by_bad_bytes = insert(:alert, workbench: workbench, message: <<0xFF, 0xFE>> <> "OOMKilled pod")
      by_unicode   = insert(:alert, workbench: workbench, message: "zużycie pamięci")
      # LIKE wildcards in the search match literally
      by_percent    = insert(:alert, workbench: workbench, title: "cpu at 100% usage")
      insert(:alert, workbench: workbench, title: "cpu at 1000 usage")
      by_underscore = insert(:alert, workbench: workbench, title: "disk_full")
      insert(:alert, workbench: workbench, title: "diskXfull")

      query = """
        query Workbench($id: ID!, $q: String) {
          workbench(id: $id) {
            alerts(first: 10, q: $q) {
              edges { node { id } }
            }
          }
        }
      """

      for {q, expected} <- [
        {"highcpu", [by_title]},
        {"NEARLY", [by_message]},
        {"crashloop", [by_tag]},
        {"oomkilled", [by_bad_bytes]},
        {"pamięci", [by_unicode]},
        {"100%", [by_percent]},
        {"disk_full", [by_underscore]}
      ] do
        {:ok, %{data: %{"workbench" => found}}} =
          run_query(query, %{"id" => workbench.id, "q" => q}, %{current_user: admin_user()})

        assert from_connection(found["alerts"])
               |> ids_equal(expected)
      end
    end

    test "it can filter workbench alerts by source and severity" do
      workbench = insert(:workbench)
      match = insert(:alert, workbench: workbench, type: :datadog, severity: :high)
      insert(:alert, workbench: workbench, type: :grafana, severity: :high)
      insert(:alert, workbench: workbench, type: :datadog, severity: :low)
      insert(:alert, project: workbench.project, type: :datadog, severity: :high)

      query = """
        query Workbench($id: ID!, $types: [ObservabilityWebhookType], $severities: [AlertSeverity]) {
          workbench(id: $id) {
            alerts(first: 10, types: $types, severities: $severities) {
              edges { node { id } }
            }
          }
        }
      """

      {:ok, %{data: %{"workbench" => found}}} = run_query(query, %{
        "id" => workbench.id,
        "types" => ["DATADOG"],
        "severities" => ["HIGH", "CRITICAL"]
      }, %{current_user: admin_user()})

      assert from_connection(found["alerts"])
             |> ids_equal([match])

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(query, %{"id" => workbench.id, "types" => []}, %{current_user: admin_user()})

      assert from_connection(found["alerts"]) == []
    end

    test "it can sort workbench alerts" do
      workbench = insert(:workbench)
      # zulu was created first but updated last, and alerts without a title sort last by title
      zulu     = insert(:alert, workbench: workbench, title: "Zulu", inserted_at: Timex.now() |> Timex.shift(days: -3), updated_at: Timex.now() |> Timex.shift(hours: -1))
      alpha    = insert(:alert, workbench: workbench, title: "Alpha", inserted_at: Timex.now() |> Timex.shift(days: -1), updated_at: Timex.now() |> Timex.shift(days: -1))
      untitled = insert(:alert, workbench: workbench, title: nil, inserted_at: Timex.now() |> Timex.shift(days: -2), updated_at: Timex.now() |> Timex.shift(days: -2))

      query = """
        query Workbench($id: ID!, $sort: AlertSort, $direction: SortDirection) {
          workbench(id: $id) {
            alerts(first: 10, sort: $sort, direction: $direction) {
              edges { node { id } }
            }
          }
        }
      """

      for {vars, expected} <- [
        {%{"sort" => "TITLE", "direction" => "ASC"}, [alpha, zulu, untitled]},
        {%{"sort" => "TITLE", "direction" => "DESC"}, [zulu, alpha, untitled]},
        {%{"sort" => "UPDATED_AT", "direction" => "ASC"}, [untitled, alpha, zulu]},
        {%{"sort" => "UPDATED_AT"}, [zulu, alpha, untitled]},
        {%{"direction" => "ASC"}, [untitled, alpha, zulu]}
      ] do
        {:ok, %{data: %{"workbench" => found}}} =
          run_query(query, Map.put(vars, "id", workbench.id), %{current_user: admin_user()})

        assert from_connection(found["alerts"])
               |> Enum.map(& &1["id"]) == Enum.map(expected, & &1.id)
      end
    end

    test "it can fetch workbench alert counts" do
      workbench = insert(:workbench)
      insert(:alert, workbench: workbench, type: :grafana, severity: :high)
      insert(:alert, workbench: workbench, type: :grafana, severity: :low)
      insert(:alert, workbench: workbench, type: :datadog, severity: :high)
      insert(:alert, project: workbench.project, type: :sentry, severity: :critical)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            alertCounts {
              types { type count }
              severities { severity count }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert Enum.sort_by(found["alertCounts"]["types"], & &1["type"]) == [
        %{"type" => "DATADOG", "count" => 1},
        %{"type" => "GRAFANA", "count" => 2}
      ]

      assert Enum.sort_by(found["alertCounts"]["severities"], & &1["severity"]) == [
        %{"severity" => "HIGH", "count" => 2},
        %{"severity" => "LOW", "count" => 1}
      ]
    end

    test "workbench alert and run connections report filtered total counts" do
      workbench = insert(:workbench)
      insert_list(3, :alert, workbench: workbench, severity: :high)
      insert(:alert, workbench: workbench, severity: :low)
      insert(:alert, project: workbench.project, severity: :high)
      insert_list(2, :workbench_job, workbench: workbench, status: :failed)
      insert(:workbench_job, workbench: workbench, status: :successful)
      insert(:workbench_job, status: :failed)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            alerts(first: 1) { totalCount }
            highAlerts: alerts(first: 1, severities: [HIGH]) { totalCount }
            runs(first: 1) { totalCount }
            failedRuns: runs(first: 1, statuses: [FAILED]) { totalCount }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["alerts"]["totalCount"] == 4
      assert found["highAlerts"]["totalCount"] == 3
      assert found["runs"]["totalCount"] == 3
      assert found["failedRuns"]["totalCount"] == 2
    end

    test "it exposes the plural service, value and silence url of workbench alerts" do
      workbench = insert(:workbench)
      service = insert(:service)

      payload = %{"alerts" => [
        %{"fingerprint" => "other", "values" => %{"A" => 5.0}, "silenceURL" => "https://grafana/silence/other"},
        %{
          "fingerprint" => "fp-1",
          "values" => %{"B" => 1.0, "A" => 1018071.0, "C" => 0.25},
          "valueString" => "[ var='A' value=1.018071e+06 ]",
          "silenceURL" => "https://grafana/silence/fp-1"
        },
        %{"fingerprint" => "fp-2", "valueString" => "[ var='A' value=3 ]"},
        %{"fingerprint" => "fp-dd", "values" => %{"A" => 1.0}, "silenceURL" => "https://grafana/silence/fp-dd"},
        %{"fingerprint" => "fp-nested", "values" => %{"A" => %{"x" => 1}, "B" => [1, 2]}}
      ]}

      grafana  = insert(:alert, workbench: workbench, service: service, fingerprint: "fp-1", payload: payload)
      fallback = insert(:alert, workbench: workbench, fingerprint: "fp-2", payload: payload)
      datadog  = insert(:alert, workbench: workbench, type: :datadog, fingerprint: "fp-dd", payload: payload)
      nested   = insert(:alert, workbench: workbench, fingerprint: "fp-nested", payload: payload)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            alerts(first: 10) {
              edges { node { id value silenceUrl serviceDeployment { id name } } }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      by_id = Map.new(from_connection(found["alerts"]), &{&1["id"], &1})

      assert by_id[grafana.id] == %{
        "id" => grafana.id,
        "value" => "A=1018071, B=1, C=0.25",
        "silenceUrl" => "https://grafana/silence/fp-1",
        "serviceDeployment" => %{"id" => service.id, "name" => service.name}
      }

      assert by_id[fallback.id]["value"] == "[ var='A' value=3 ]"
      refute by_id[fallback.id]["silenceUrl"]
      refute by_id[fallback.id]["serviceDeployment"]

      refute by_id[datadog.id]["value"]
      refute by_id[datadog.id]["silenceUrl"]

      # values that aren't numbers are shown as json rather than failing the field
      assert by_id[nested.id]["value"] == ~s(A={"x":1}, B=[1,2])
    end

    test "it can fetch workbench issues" do
      workbench = insert(:workbench)
      issues = insert_list(3, :issue, workbench: workbench)
      insert_list(2, :issue, workbench: insert(:workbench))

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            issues(first: 5) {
              edges { node { id title status } }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      assert from_connection(found["issues"])
             |> ids_equal(issues)
    end

    test "it can search workbench issues by title or external id" do
      workbench = insert(:workbench)
      by_title  = insert(:issue, workbench: workbench, title: "flaky deploy job")
      by_ext_id = insert(:issue, workbench: workbench, external_id: "PROD-5172", title: "unrelated")
      insert(:issue, workbench: workbench, title: "something else", external_id: "OPS-1")

      query = """
        query Workbench($id: ID!, $q: String) {
          workbench(id: $id) {
            id
            issues(first: 5, q: $q) {
              edges { node { id } }
            }
          }
        }
      """

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(query, %{"id" => workbench.id, "q" => "flaky"}, %{current_user: admin_user()})

      assert from_connection(found["issues"])
             |> ids_equal([by_title])

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(query, %{"id" => workbench.id, "q" => "prod-51"}, %{current_user: admin_user()})

      assert from_connection(found["issues"])
             |> ids_equal([by_ext_id])
    end

    test "it can filter workbench issues by status and provider" do
      workbench = insert(:workbench)
      match = insert(:issue, workbench: workbench, status: :open, provider: :github, title: "keep")
      insert(:issue, workbench: workbench, status: :completed, provider: :github, title: "wrong status")
      insert(:issue, workbench: workbench, status: :open, provider: :linear, title: "wrong provider")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!, $statuses: [IssueStatus], $providers: [IssueWebhookProvider]) {
          workbench(id: $id) {
            issues(first: 10, statuses: $statuses, providers: $providers) {
              edges { node { id } }
            }
          }
        }
      """, %{"id" => workbench.id, "statuses" => ["OPEN"], "providers" => ["GITHUB"]}, %{current_user: admin_user()})

      assert from_connection(found["issues"])
             |> ids_equal([match])
    end

    test "empty status or provider filters return no issues" do
      workbench = insert(:workbench)
      insert(:issue, workbench: workbench)

      query = """
        query Workbench($id: ID!, $statuses: [IssueStatus], $providers: [IssueWebhookProvider]) {
          workbench(id: $id) {
            issues(first: 10, statuses: $statuses, providers: $providers) {
              edges { node { id } }
            }
          }
        }
      """

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(query, %{"id" => workbench.id, "statuses" => []}, %{current_user: admin_user()})

      assert from_connection(found["issues"]) == []

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(query, %{"id" => workbench.id, "providers" => []}, %{current_user: admin_user()})

      assert from_connection(found["issues"]) == []
    end

    test "it can sort workbench issues by title" do
      workbench = insert(:workbench)
      later  = insert(:issue, workbench: workbench, title: "Zulu issue")
      earlier = insert(:issue, workbench: workbench, title: "Alpha issue")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            issues(first: 10, sort: TITLE, direction: ASC) {
              edges { node { id } }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert from_connection(found["issues"])
             |> Enum.map(& &1["id"]) == [earlier.id, later.id]
    end

    test "it can fetch workbench issue counts" do
      workbench = insert(:workbench)
      insert(:issue, workbench: workbench, status: :open, provider: :github)
      insert(:issue, workbench: workbench, status: :open, provider: :github)
      insert(:issue, workbench: workbench, status: :completed, provider: :linear)
      insert(:issue, workbench: insert(:workbench), status: :open, provider: :github)

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            issueCounts {
              providers { provider count }
              statuses { status count }
            }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      providers = Map.new(found["issueCounts"]["providers"], & {&1["provider"], &1["count"]})
      statuses  = Map.new(found["issueCounts"]["statuses"], & {&1["status"], &1["count"]})

      assert providers == %{"GITHUB" => 2, "LINEAR" => 1}
      assert statuses == %{"OPEN" => 2, "COMPLETED" => 1}
    end

    test "it can filter workbench issue counts by search and provider" do
      workbench = insert(:workbench)
      insert(:issue, workbench: workbench, status: :open, provider: :github, title: "fix the scraper")
      insert(:issue, workbench: workbench, status: :completed, provider: :github, title: "scraper is slow")
      insert(:issue, workbench: workbench, status: :open, provider: :linear, title: "scraper on linear")
      insert(:issue, workbench: workbench, status: :open, provider: :github, title: "something else")

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!, $q: String, $providers: [IssueWebhookProvider]) {
          workbench(id: $id) {
            issueCounts(q: $q, providers: $providers) {
              providers { provider count }
              statuses { status count }
            }
          }
        }
      """, %{"id" => workbench.id, "q" => "scraper", "providers" => ["GITHUB"]}, %{current_user: admin_user()})

      providers = Map.new(found["issueCounts"]["providers"], & {&1["provider"], &1["count"]})
      statuses  = Map.new(found["issueCounts"]["statuses"], & {&1["status"], &1["count"]})

      assert providers == %{"GITHUB" => 2}
      assert statuses == %{"OPEN" => 1, "COMPLETED" => 1}
    end

    test "users field returns users from user and group policy bindings on the workbench" do
      user_direct = insert(:user)
      group = insert(:group)
      user_via_group = insert(:user)
      insert(:group_member, group: group, user: user_via_group)
      other = insert(:user)

      workbench =
        insert(:workbench,
          read_bindings: [%{user_id: user_direct.id}, %{group_id: group.id}]
        )

      viewer = admin_user()

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            users { id }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: viewer})

      assert found["id"] == workbench.id
      user_ids = Enum.map(found["users"], & &1["id"]) |> MapSet.new()

      assert MapSet.equal?(
               user_ids,
               MapSet.new([user_direct.id, user_via_group.id, viewer.id])
             )

      refute MapSet.member?(user_ids, other.id)
    end

    test "users field returns users from user and group bindings on the project" do
      user_proj = insert(:user)
      proj_group = insert(:group)
      user_proj_via_group = insert(:user)
      insert(:group_member, group: proj_group, user: user_proj_via_group)
      other = insert(:user)

      project =
        insert(:project,
          read_bindings: [%{user_id: user_proj.id}, %{group_id: proj_group.id}]
        )

      workbench = insert(:workbench, project: project)

      viewer = admin_user()

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            users { id }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: viewer})

      assert found["id"] == workbench.id
      user_ids = Enum.map(found["users"], & &1["id"]) |> MapSet.new()

      assert MapSet.equal?(
               user_ids,
               MapSet.new([user_proj.id, user_proj_via_group.id, viewer.id])
             )

      refute MapSet.member?(user_ids, other.id)
    end

    test "users field returns users from user and group bindings on deployment settings (global)" do
      user_global = insert(:user)
      global_group = insert(:group)
      user_global_via_group = insert(:user)
      insert(:group_member, group: global_group, user: user_global_via_group)
      other = insert(:user)

      deployment_settings(
        read_bindings: [%{user_id: user_global.id}, %{group_id: global_group.id}]
      )

      workbench = insert(:workbench)

      viewer = admin_user()

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            users { id }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: viewer})

      assert found["id"] == workbench.id
      user_ids = Enum.map(found["users"], & &1["id"]) |> MapSet.new()

      assert MapSet.equal?(
               user_ids,
               MapSet.new([user_global.id, user_global_via_group.id, viewer.id])
             )

      refute MapSet.member?(user_ids, other.id)
    end

    test "users field includes users marked as admins" do
      regular = insert(:user)
      admin = insert(:user, roles: %{admin: true})
      unrelated = insert(:user)

      workbench =
        insert(:workbench, read_bindings: [%{user_id: regular.id}])

      {:ok, %{data: %{"workbench" => found}}} = run_query("""
        query Workbench($id: ID!) {
          workbench(id: $id) {
            id
            users { id }
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      user_ids = Enum.map(found["users"], & &1["id"]) |> MapSet.new()

      assert MapSet.member?(user_ids, regular.id)
      assert MapSet.member?(user_ids, admin.id)
      refute MapSet.member?(user_ids, unrelated.id)
    end
  end

  describe "workbenchJob" do
    test "it can fetch a workbench job by id" do
      job = insert(:workbench_job)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            status
            prompt
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert found["status"] == to_string(job.status) |> String.upcase()
    end

    test "it sideloads associated dashboards and monitors" do
      job = insert(:workbench_job)
      dashboard = insert(:dashboard, workbench: job.workbench)
      monitor = insert(:monitor, workbench: job.workbench)

      dashboard_association =
        insert(:workbench_job_association, workbench_job: job, dashboard: dashboard)

      monitor_association =
        insert(:workbench_job_association,
          workbench_job: job,
          dashboard: nil,
          monitor: monitor
        )

      {:ok, %{data: %{"workbenchJob" => found}}} =
        run_query(
          """
          query WorkbenchJob($id: ID!) {
            workbenchJob(id: $id) {
              associations {
                id
                dashboard { id name }
                monitor { id name }
              }
            }
          }
          """,
          %{"id" => job.id},
          %{current_user: admin_user()}
        )

      assert MapSet.new(Enum.map(found["associations"], & &1["id"])) ==
               MapSet.new([dashboard_association.id, monitor_association.id])

      assert Enum.any?(found["associations"], &(get_in(&1, ["dashboard", "id"]) == dashboard.id))
      assert Enum.any?(found["associations"], &(get_in(&1, ["monitor", "id"]) == monitor.id))
    end

    test "it returns queuedPromptCount for unconsumed prompts" do
      job = insert(:workbench_job)
      insert_list(2, :queued_prompt, workbench_job: job)
      insert(:queued_prompt, workbench_job: job, consumed_at: DateTime.utc_now())

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            queuedPromptCount
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert found["queuedPromptCount"] == 2
    end

    test "it returns queuedPromptSummary ready/pending breakdown" do
      job = insert(:workbench_job)
      next_at = DateTime.utc_now() |> DateTime.add(30, :minute) |> DateTime.truncate(:second)
      insert(:queued_prompt, workbench_job: job)
      insert(:queued_prompt,
        workbench_job: job,
        dequeable_at: next_at
      )
      insert(:queued_prompt,
        workbench_job: job,
        dequeable_at: DateTime.add(next_at, 60, :minute)
      )
      insert(:queued_prompt, workbench_job: job, consumed_at: DateTime.utc_now())

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            queuedPromptCount
            queuedPromptSummary {
              readyCount
              pendingCount
              nextAt
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["queuedPromptCount"] == 3
      assert found["queuedPromptSummary"]["readyCount"] == 1
      assert found["queuedPromptSummary"]["pendingCount"] == 2
      assert found["queuedPromptSummary"]["nextAt"]
    end

    test "it lists unconsumed queued prompts ordered by dequeableAt" do
      job = insert(:workbench_job)
      later = insert(:queued_prompt,
        workbench_job: job,
        prompt: "later",
        dequeable_at: DateTime.utc_now() |> DateTime.add(60, :minute)
      )
      sooner = insert(:queued_prompt,
        workbench_job: job,
        prompt: "sooner",
        dequeable_at: DateTime.utc_now() |> DateTime.add(5, :minute)
      )
      insert(:queued_prompt,
        workbench_job: job,
        prompt: "consumed",
        consumed_at: DateTime.utc_now()
      )

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            queuedPrompts(first: 10) {
              edges {
                node {
                  id
                  prompt
                }
              }
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      ids = Enum.map(found["queuedPrompts"]["edges"], & &1["node"]["id"])
      assert ids == [sooner.id, later.id]
    end

    test "it returns the UI URL for a workbench job" do
      job = insert(:workbench_job)

      {:ok, %{data: %{"workbenchJob" => found}}} =
        run_query(
          """
            query WorkbenchJob($id: ID!) {
              workbenchJob(id: $id) {
                url
              }
            }
          """,
          %{"id" => job.id},
          %{current_user: admin_user()}
        )

      assert URI.parse(found["url"]).path == "/workbenches/#{job.workbench_id}/jobs/#{job.id}"
    end

    test "it can sideload chatbotMessage on a workbench job" do
      job = insert(:workbench_job)
      msg = insert(:chatbot_message, workbench_job: job)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            chatbotMessage {
              id
              message
              channel
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert found["chatbotMessage"]["id"] == msg.id
      assert found["chatbotMessage"]["message"] == "chatbot message body"
      assert found["chatbotMessage"]["channel"] == "C-test-channel"
    end

    test "users with read access to the workbench can fetch workbench jobs" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      job = insert(:workbench_job, workbench: workbench)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
          }
        }
      """, %{"id" => job.id}, %{current_user: user})

      assert found["id"] == job.id
    end

    test "it hides a cluster the job reader cannot access" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      cluster = insert(:cluster)
      job = insert(:workbench_job, workbench: workbench, cluster: cluster, user: user)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            cluster { id handle name }
          }
        }
      """, %{"id" => job.id}, %{current_user: user})

      assert found["cluster"] == nil
    end

    test "it returns a cluster the job reader can access" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      cluster = insert(:cluster, read_bindings: [%{user_id: user.id}])
      job = insert(:workbench_job, workbench: workbench, cluster: cluster, user: user)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            cluster { id handle }
          }
        }
      """, %{"id" => job.id}, %{current_user: user})

      assert found["cluster"]["id"] == cluster.id
      assert found["cluster"]["handle"] == cluster.handle
    end

    test "users without read access cannot fetch workbench jobs" do
      user = insert(:user)
      workbench = insert(:workbench)
      job = insert(:workbench_job, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
          }
        }
      """, %{"id" => job.id}, %{current_user: user})
    end

    test "it can fetch activities for a workbench job" do
      job = insert(:workbench_job)
      activities = insert_list(3, :workbench_job_activity, workbench_job: job, type: :coding)
      insert_list(2, :workbench_job_activity)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            activities(first: 10) {
              edges { node { id status type } }
              pageInfo { hasNextPage endCursor }
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert from_connection(found["activities"])
             |> ids_equal(activities)
    end

    test "it can filter activities by status" do
      job = insert(:workbench_job)
      pending = insert(:workbench_job_activity,
        workbench_job: job,
        type: :function,
        status: :needs_approval
      )
      insert(:workbench_job_activity, workbench_job: job, type: :coding, status: :successful)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!, $status: WorkbenchJobActivityStatus) {
          workbenchJob(id: $id) {
            id
            activities(first: 10, status: $status) {
              edges { node { id status } }
            }
          }
        }
      """, %{"id" => job.id, "status" => "NEEDS_APPROVAL"}, %{current_user: admin_user()})

      [node] = from_connection(found["activities"])
      assert node["id"] == pending.id
      assert node["status"] == "NEEDS_APPROVAL"
    end

    test "it can paginate activities" do
      job = insert(:workbench_job)
      insert_list(5, :workbench_job_activity, workbench_job: job, type: :coding)

      {:ok, %{data: %{"workbenchJob" => first_page}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            activities(first: 2) {
              edges { node { id } }
              pageInfo { hasNextPage endCursor }
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      conn = first_page["activities"]
      assert length(from_connection(conn)) == 2
      assert conn["pageInfo"]["hasNextPage"] == true
      assert conn["pageInfo"]["endCursor"] != nil

      {:ok, %{data: %{"workbenchJob" => second_page}}} = run_query("""
        query WorkbenchJob($id: ID!, $after: String!) {
          workbenchJob(id: $id) {
            id
            activities(first: 10, after: $after) {
              edges { node { id } }
              pageInfo { hasNextPage }
            }
          }
        }
      """, %{"id" => job.id, "after" => conn["pageInfo"]["endCursor"]}, %{current_user: admin_user()})

      assert length(from_connection(second_page["activities"])) == 3
      assert second_page["activities"]["pageInfo"]["hasNextPage"] == false
    end

    test "it can fetch result for a workbench job (has_one)" do
      job = insert(:workbench_job, result: %{working_theory: "theory", conclusion: "done"})

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            result {
              id
              workingTheory
              conclusion
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert found["result"]["workingTheory"] == "theory"
      assert found["result"]["conclusion"] == "done"
    end

    test "it can fetch eval result for a workbench job (has_one)" do
      workbench = insert(:workbench)
      eval = insert(:workbench_eval, workbench: workbench)
      job = insert(:workbench_job, workbench: workbench)
      eval_result =
        insert(:workbench_eval_result,
          workbench_eval: eval,
          workbench_job: job,
          grade: 9,
          feedback: %{summary: "strong result", prompt: "p", result: "r", logic: "l"}
        )

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!) {
          workbenchJob(id: $id) {
            id
            evalResult {
              id
              grade
              feedback { summary }
            }
          }
        }
      """, %{"id" => job.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert found["evalResult"]["id"] == eval_result.id
      assert found["evalResult"]["grade"] == 9
      assert found["evalResult"]["feedback"]["summary"] == "strong result"
    end

    test "it resolves logsTool with the native Plural logs tool" do
      workbench = insert(:workbench, configuration: %{observability: %{logs: true}})
      job = insert(:workbench_job, workbench: workbench)
      service = insert(:service)

      expect(Console.Logs.Provider, :query, fn query ->
        assert query.service_id == service.id
        assert query.query == "level:error"
        assert query.limit == 10

        {:ok,
         [
           %Console.Logs.Line{
             timestamp: DateTime.utc_now(),
             log: "database connection failed",
             facets: [%{key: "service", value: "api"}]
           }
         ]}
      end)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!, $arguments: Json) {
          workbenchJob(id: $id) {
            logsTool(name: "plrl_logs", arguments: $arguments) {
              timestamp
              message
              labels
            }
          }
        }
      """, %{
        "id" => job.id,
        "arguments" => Jason.encode!(%{"service_id" => service.id, "query" => "level:error", "limit" => 10})
      }, %{current_user: admin_user()})

      [log] = found["logsTool"]
      assert log["timestamp"]
      assert log["message"] == "database connection failed"
      assert log["labels"] == %{"service" => "api"}
    end

    test "it resolves metricsTool using the generated observability metrics tool name and parses GraphQL output" do
      workbench = insert(:workbench)
      tool = insert(:workbench_tool,
        project: workbench.project,
        name: "prom",
        tool: :prometheus,
        categories: [:metrics],
        configuration: %{
          prometheus: %{url: "https://prom.example.com", token: "token", tenant_id: nil}
        }
      )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)
      job = insert(:workbench_job, workbench: workbench)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)
      expect(Stub, :metrics, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.seconds(30)
        assert input.query == "sum(rate(http_requests_total[5m]))"
        assert input.step == "30s"

        {:ok,
         %MetricsQueryOutput{
           metrics: [
             %MetricPoint{
               timestamp: Google.Protobuf.from_datetime(now),
               name: "http_requests_total",
               value: :nan,
               labels: %{"service" => "api"}
             },
             %MetricPoint{
               timestamp: Google.Protobuf.from_datetime(now),
               name: "http_requests_total",
               value: :infinity,
               labels: %{"service" => "api"}
             },
             %MetricPoint{
               timestamp: Google.Protobuf.from_datetime(now),
               name: "http_requests_total",
               value: :negative_infinity,
               labels: %{"service" => "api"}
             },
             %MetricPoint{
               timestamp: Google.Protobuf.from_datetime(now),
               name: "http_requests_total",
               value: 42.5,
               labels: %{"service" => "api", "method" => "GET"}
             }
           ]
         }}
      end)

      tool_name = "workbench_observability_metrics_prom"

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!, $name: String!, $arguments: Json) {
          workbenchJob(id: $id) {
            id
            metricsTool(name: $name, arguments: $arguments) {
              timestamp
              name
              value
              labels
            }
          }
        }
      """, %{
        "id" => job.id,
        "name" => tool_name,
        "arguments" => Jason.encode!(%{"query" => "sum(rate(http_requests_total[5m]))", "step" => "30s"})
      }, %{current_user: admin_user()})

      assert found["id"] == job.id
      [metric] = found["metricsTool"]
      assert metric["timestamp"]
      assert metric["name"] == "http_requests_total"
      assert metric["value"] == 42.5
      assert metric["labels"] == %{"service" => "api", "method" => "GET"}

      {:ok, %{errors: [_ | _]}} = run_query("""
        query WorkbenchJob($id: ID!, $arguments: Json) {
          workbenchJob(id: $id) {
            id
            metricsTool(name: "prom", arguments: $arguments) {
              name
            }
          }
        }
      """, %{
        "id" => job.id,
        "arguments" => Jason.encode!(%{"query" => "sum(rate(http_requests_total[5m]))", "step" => "30s"})
      }, %{current_user: admin_user()})
    end

    test "it resolves metricsSeriesTool as grouped series without non-finite samples" do
      workbench = insert(:workbench)
      tool = insert(:workbench_tool,
        project: workbench.project,
        name: "prom",
        tool: :prometheus,
        categories: [:metrics],
        configuration: %{
          prometheus: %{url: "https://prom.example.com", token: "token", tenant_id: nil}
        }
      )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)
      job = insert(:workbench_job, workbench: workbench)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)
      expect(Stub, :metrics_series, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.seconds(30)
        assert input.query == "sum(rate(http_requests_total[5m])) by (method)"
        assert input.step == "30s"

        {:ok,
         %MetricsSeriesOutput{
           series: [
             %MetricSeries{
               name: "http_requests_total",
               labels: %{"method" => "GET"},
               samples: [
                 %MetricSample{timestamp: Google.Protobuf.from_datetime(now), value: :nan},
                 %MetricSample{timestamp: Google.Protobuf.from_datetime(now), value: 42.5}
               ]
             },
             %MetricSeries{
               name: "http_requests_total",
               labels: %{"method" => "POST"},
               samples: [%MetricSample{timestamp: Google.Protobuf.from_datetime(now), value: :negative_infinity}]
             }
           ]
         }}
      end)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!, $name: String!, $arguments: Json) {
          workbenchJob(id: $id) {
            metricsSeriesTool(name: $name, arguments: $arguments) {
              name
              metric
              values { timestamp value }
            }
          }
        }
      """, %{
        "id" => job.id,
        "name" => "workbench_observability_metrics_prom",
        "arguments" => Jason.encode!(%{"query" => "sum(rate(http_requests_total[5m])) by (method)", "step" => "30s"})
      }, %{current_user: admin_user()})

      assert found["metricsSeriesTool"] == [
               %{
                 "name" => "http_requests_total",
                 "metric" => %{"method" => "GET"},
                 "values" => [%{"timestamp" => "#{DateTime.to_unix(now)}", "value" => "42.5"}]
               }
             ]
    end

    test "metricsSeriesTool never lists attached MCP servers" do
      workbench = insert(:workbench)
      prom = insert(:workbench_tool,
        project: workbench.project,
        name: "prom",
        tool: :prometheus,
        categories: [:metrics],
        configuration: %{prometheus: %{url: "https://prom.example.com", token: "token", tenant_id: nil}}
      )
      server = insert(:mcp_server, name: "example", url: "http://localhost:3001/mcp")
      mcp = insert(:workbench_tool, project: workbench.project, name: "example", tool: :mcp, categories: [:integration], mcp_server: server)

      insert(:workbench_tool_association, workbench: workbench, tool: prom)
      insert(:workbench_tool_association, workbench: workbench, tool: mcp)
      job = insert(:workbench_job, workbench: workbench)

      reject(&Console.AI.Workbench.MCP.expand_tools/2)
      reject(&Console.AI.Workbench.MCP.list_tools/1)

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)
      expect(Stub, :metrics_series, fn :mock_conn, _input, _opts ->
        {:ok, %MetricsSeriesOutput{series: []}}
      end)

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!, $name: String!, $arguments: Json) {
          workbenchJob(id: $id) {
            metricsSeriesTool(name: $name, arguments: $arguments) { name }
          }
        }
      """, %{
        "id" => job.id,
        "name" => "workbench_observability_metrics_prom",
        "arguments" => Jason.encode!(%{"query" => "up", "step" => "5m"})
      }, %{current_user: admin_user()})

      assert found["metricsSeriesTool"] == []
    end

    test "it returns gRPC metrics errors as GraphQL errors" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "prom",
          tool: :prometheus,
          categories: [:metrics],
          configuration: %{
            prometheus: %{url: "https://prom.example.com", token: "token", tenant_id: nil}
          }
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)
      job = insert(:workbench_job, workbench: workbench)

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)

      expect(Stub, :metrics, fn :mock_conn, input, _opts ->
        assert %Toolquery.TimeRange{start: start_ts, end: end_ts} = input.range

        assert DateTime.diff(
                 Google.Protobuf.to_datetime(end_ts),
                 Google.Protobuf.to_datetime(start_ts),
                 :second
               ) == 3600

        {:error, %GRPC.RPCError{status: 3, message: "time range is required"}}
      end)

      assert {:ok, %{errors: [%{message: "time range is required"}]}} =
               run_query(
                 """
                 query WorkbenchJob($id: ID!, $arguments: Json) {
                   workbenchJob(id: $id) {
                     metricsTool(
                       name: "workbench_observability_metrics_prom",
                       arguments: $arguments
                     ) {
                       name
                     }
                   }
                 }
                 """,
                 %{"id" => job.id, "arguments" => Jason.encode!(%{"query" => "up"})},
                 %{current_user: admin_user()}
               )
    end

    test "it resolves tracesTool using the generated observability traces tool name and parses GraphQL output" do
      workbench = insert(:workbench)
      tool = insert(:workbench_tool,
        project: workbench.project,
        name: "tempo",
        tool: :tempo,
        categories: [:traces],
        configuration: %{
          tempo: %{url: "https://tempo.example.com", token: "token", tenant_id: nil}
        }
      )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)
      job = insert(:workbench_job, workbench: workbench)
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      ten_seconds_later = DateTime.add(now, 10, :second)

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)
      expect(Stub, :traces, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.minutes(5)
        assert input.query == "{ service.name = \"checkout\" }"
        assert input.limit == 50

        {:ok,
         %TracesQueryOutput{
           spans: [
             %TraceSpan{
               trace_id: "trace-1",
               span_id: "span-1",
               parent_id: "parent-1",
               name: "GET /checkout",
               service: "checkout",
               start: Google.Protobuf.from_datetime(now),
               end: Google.Protobuf.from_datetime(ten_seconds_later),
               tags: %{"http.method" => "GET"}
             }
           ]
         }}
      end)

      tool_name = "workbench_observability_traces_tempo"

      {:ok, %{data: %{"workbenchJob" => found}}} = run_query("""
        query WorkbenchJob($id: ID!, $name: String!, $arguments: Json) {
          workbenchJob(id: $id) {
            id
            tracesTool(name: $name, arguments: $arguments) {
              traceId
              spanId
              parentId
              name
              service
              start
              end
              tags
            }
          }
        }
      """, %{
        "id" => job.id,
        "name" => tool_name,
        "arguments" => Jason.encode!(%{"query" => "{ service.name = \"checkout\" }", "limit" => 50})
      }, %{current_user: admin_user()})

      assert found["id"] == job.id
      [trace] = found["tracesTool"]
      assert trace["traceId"] == "trace-1"
      assert trace["spanId"] == "span-1"
      assert trace["parentId"] == "parent-1"
      assert trace["name"] == "GET /checkout"
      assert trace["service"] == "checkout"
      assert trace["start"]
      assert trace["end"]
      assert trace["tags"] == %{"http.method" => "GET"}
    end
  end

  describe "workbenchJobActivities" do
    test "it can list activities needing approval for readable workbenches" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      job = insert(:workbench_job, workbench: workbench)
      pending =
        insert_list(2, :workbench_job_activity,
          workbench_job: job,
          type: :function,
          status: :needs_approval
        )
      insert(:workbench_job_activity,
        workbench_job: job,
        type: :function,
        status: :successful
      )
      insert(:workbench_job_activity, type: :function, status: :needs_approval)

      {:ok, %{data: %{"workbenchJobActivities" => found}}} = run_query("""
        query WorkbenchJobActivities($status: WorkbenchJobActivityStatus!) {
          workbenchJobActivities(first: 10, status: $status) {
            edges { node { id status type } }
          }
        }
      """, %{"status" => "NEEDS_APPROVAL"}, %{current_user: user})

      nodes = from_connection(found)
      assert length(nodes) == 2
      assert Enum.all?(nodes, &(&1["status"] == "NEEDS_APPROVAL"))
      assert ids_equal(nodes, pending)
    end
  end

  describe "workbenchJobActivity" do
    test "it can fetch a workbench job activity by id" do
      user = insert(:user)

      activity =
        insert(:workbench_job_activity,
          workbench_job: insert(:workbench_job),
          user: user,
          type: :coding,
          status: :running,
          prompt: "fix the bug"
        )

      {:ok, %{data: %{"workbenchJobActivity" => found}}} = run_query("""
        query WorkbenchJobActivity($id: ID!) {
          workbenchJobActivity(id: $id) {
            id
            status
            type
            prompt
            user {
              id
            }
          }
        }
      """, %{"id" => activity.id}, %{current_user: admin_user()})

      assert found["id"] == activity.id
      assert found["status"] == "RUNNING"
      assert found["type"] == "CODING"
      assert found["prompt"] == "fix the bug"
      assert found["user"]["id"] == user.id
    end

    test "thought metrics resolve as series and flat points for both stored shapes" do
      activity = insert(:workbench_job_activity, workbench_job: insert(:workbench_job), type: :coding)
      t1 = ~U[2026-10-19 00:00:00Z]
      t2 = ~U[2026-10-19 00:01:00Z]

      {:ok, _} =
        %Console.Schema.WorkbenchJobThought{}
        |> Console.Schema.WorkbenchJobThought.changeset(%{
          activity_id: activity.id,
          content: "series",
          attributes: %{series: [%{name: "up", labels: %{"pod" => "a"}, samples: [%{timestamp: t1, value: 1.0}, %{timestamp: t2, value: 2.0}]}]}
        })
        |> Console.Repo.insert()

      {:ok, _} =
        %Console.Schema.WorkbenchJobThought{}
        |> Console.Schema.WorkbenchJobThought.changeset(%{
          activity_id: activity.id,
          content: "legacy",
          attributes: %{metrics: [
            %{name: "up", labels: %{"pod" => "b"}, timestamp: t1, value: 3.0},
            %{name: "up", labels: %{"pod" => "b"}, timestamp: t2, value: 4.0}
          ]}
        })
        |> Console.Repo.insert()

      {:ok, %{data: %{"workbenchJobActivity" => found}}} = run_query("""
        query WorkbenchJobActivity($id: ID!) {
          workbenchJobActivity(id: $id) {
            thoughts {
              content
              attributes {
                series { name metric values { timestamp value } }
                metrics { name value labels }
              }
            }
          }
        }
      """, %{"id" => activity.id}, %{current_user: admin_user()})

      by_content = Map.new(found["thoughts"], &{&1["content"], &1["attributes"]})
      values = fn a, b -> [%{"timestamp" => "#{DateTime.to_unix(t1)}", "value" => a}, %{"timestamp" => "#{DateTime.to_unix(t2)}", "value" => b}] end

      assert by_content["series"]["series"] == [%{"name" => "up", "metric" => %{"pod" => "a"}, "values" => values.("1.0", "2.0")}]
      assert by_content["series"]["metrics"] == [
               %{"name" => "up", "value" => 1.0, "labels" => %{"pod" => "a"}},
               %{"name" => "up", "value" => 2.0, "labels" => %{"pod" => "a"}}
             ]

      assert by_content["legacy"]["series"] == [%{"name" => "up", "metric" => %{"pod" => "b"}, "values" => values.("3.0", "4.0")}]
      assert length(by_content["legacy"]["metrics"]) == 2
    end

    test "users with read access to the workbench can fetch workbench job activities" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      job = insert(:workbench_job, workbench: workbench)
      activity = insert(:workbench_job_activity, workbench_job: job, type: :plan)

      {:ok, %{data: %{"workbenchJobActivity" => found}}} = run_query("""
        query WorkbenchJobActivity($id: ID!) {
          workbenchJobActivity(id: $id) {
            id
          }
        }
      """, %{"id" => activity.id}, %{current_user: user})

      assert found["id"] == activity.id
    end

    test "users without read access cannot fetch workbench job activities" do
      user = insert(:user)
      workbench = insert(:workbench)
      job = insert(:workbench_job, workbench: workbench)
      activity = insert(:workbench_job_activity, workbench_job: job)

      {:ok, %{errors: [_ | _]}} = run_query("""
        query WorkbenchJobActivity($id: ID!) {
          workbenchJobActivity(id: $id) {
            id
          }
        }
      """, %{"id" => activity.id}, %{current_user: user})
    end

    test "it can fetch embedded result on a workbench job activity" do
      job = insert(:workbench_job)
      tool = insert(:workbench_tool)

      activity =
        insert(:workbench_job_activity,
          workbench_job: job,
          type: :coding,
          result: %{
            output: "done",
            explanation: "Check the rollout status before approving further changes.",
            function_call: %{
              name: "rollout_status",
              input: %{"namespace" => "default", "deployment" => "api"},
              tool_id: tool.id
            },
            kube_request: %{
              handle: "prod-cluster",
              method: "GET",
              path: "/apis/apps/v1/namespaces/default/deployments/api",
              query_params: %{"pretty" => "true"},
              content_type: "application/json"
            },
            job_update: %{diff: "a -> b", working_theory: "theory", conclusion: "ok"}
          }
        )

      {:ok, %{data: %{"workbenchJobActivity" => found}}} = run_query("""
        query WorkbenchJobActivity($id: ID!) {
          workbenchJobActivity(id: $id) {
            id
            result {
              output
              explanation
              functionCall {
                name
                input
                toolId
              }
              kubeRequest {
                handle
                method
                path
                body
                queryParams
                contentType
              }
              jobUpdate {
                diff
                workingTheory
                conclusion
              }
            }
          }
        }
      """, %{"id" => activity.id}, %{current_user: admin_user()})

      assert found["id"] == activity.id
      assert found["result"]["output"] == "done"
      assert found["result"]["explanation"] == "Check the rollout status before approving further changes."
      assert found["result"]["functionCall"]["name"] == "rollout_status"
      assert found["result"]["functionCall"]["input"] == %{"namespace" => "default", "deployment" => "api"}
      assert found["result"]["functionCall"]["toolId"] == tool.id
      assert found["result"]["kubeRequest"]["handle"] == "prod-cluster"
      assert found["result"]["kubeRequest"]["method"] == "GET"
      assert found["result"]["kubeRequest"]["path"] == "/apis/apps/v1/namespaces/default/deployments/api"
      assert found["result"]["kubeRequest"]["body"] == nil
      assert found["result"]["kubeRequest"]["queryParams"] == %{"pretty" => "true"}
      assert found["result"]["kubeRequest"]["contentType"] == "application/json"
      assert found["result"]["jobUpdate"]["diff"] == "a -> b"
      assert found["result"]["jobUpdate"]["workingTheory"] == "theory"
      assert found["result"]["jobUpdate"]["conclusion"] == "ok"
    end

    test "it redacts secret values in kube request bodies" do
      body = Jason.encode!(%{
        "kind" => "Secret",
        "stringData" => %{"token" => "super-secret"}
      })

      activity =
        insert(:workbench_job_activity,
          workbench_job: insert(:workbench_job),
          type: :kubernetes,
          result: %{
            kube_request: %{
              handle: "prod-cluster",
              method: "PATCH",
              path: "/api/v1/namespaces/default/secrets/database",
              body: body,
              content_type: "application/merge-patch+json"
            }
          }
        )

      {:ok, %{data: %{"workbenchJobActivity" => found}}} = run_query("""
        query WorkbenchJobActivity($id: ID!) {
          workbenchJobActivity(id: $id) {
            result {
              kubeRequest {
                body
              }
            }
          }
        }
      """, %{"id" => activity.id}, %{current_user: admin_user()})

      assert found["result"]["kubeRequest"]["body"] =~ "*****"
      refute found["result"]["kubeRequest"]["body"] =~ "super-secret"
    end

  end

  describe "workbench_tools" do
    test "it can fetch workbench tools" do
      tools = insert_list(3, :workbench_tool)

      {:ok, %{data: %{"workbenchTools" => found}}} = run_query("""
        query {
          workbenchTools(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal(tools)
    end

    test "it can search" do
      tool = insert(:workbench_tool, name: "my_http_tool")
      insert(:workbench_tool, name: "other_tool")

      {:ok, %{data: %{"workbenchTools" => found}}} = run_query("""
        query {
          workbenchTools(first: 5, q: "my_http") {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal([tool])
    end

    test "it can respect rbac" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      tools = insert_list(2, :workbench_tool, project: project)
      insert_list(3, :workbench_tool)

      {:ok, %{data: %{"workbenchTools" => found}}} = run_query("""
        query {
          workbenchTools(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal(tools)
    end

    test "it can filter by projectId" do
      project_a = insert(:project)
      project_b = insert(:project)
      tools_a = insert_list(2, :workbench_tool, project: project_a)
      insert_list(2, :workbench_tool, project: project_b)

      {:ok, %{data: %{"workbenchTools" => found}}} = run_query("""
        query WorkbenchTools($projectId: ID!) {
          workbenchTools(first: 5, projectId: $projectId) {
            edges { node { id } }
          }
        }
      """, %{"projectId" => project_a.id}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal(tools_a)
    end
  end

  describe "workbenchAlerts" do
    test "user only sees alerts for workbenches they have access to" do
      user      = insert(:user)
      project   = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      alerts    = insert_list(2, :alert, workbench: workbench, project: project)

      other_project = insert(:project)
      other_workbench = insert(:workbench, project: other_project)
      insert_list(3, :alert, workbench: other_workbench, project: other_project)

      {:ok, %{data: %{"workbenchAlerts" => found}}} = run_query("""
        query {
          workbenchAlerts(first: 10) {
            edges { node { id title } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal(alerts)
    end

    test "user with no workbench access sees no alerts" do
      user = insert(:user)
      project = insert(:project)
      workbench = insert(:workbench, project: project)
      insert_list(2, :alert, workbench: workbench, project: project)

      {:ok, %{data: %{"workbenchAlerts" => found}}} = run_query("""
        query {
          workbenchAlerts(first: 10) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> Enum.empty?()
    end
  end

  describe "workbenchIssues" do
    test "user only sees issues for workbenches they have access to" do
      user      = insert(:user)
      project   = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      issues    = insert_list(2, :issue, workbench: workbench)

      other_project = insert(:project)
      other_workbench = insert(:workbench, project: other_project)
      insert_list(3, :issue, workbench: other_workbench)

      {:ok, %{data: %{"workbenchIssues" => found}}} = run_query("""
        query {
          workbenchIssues(first: 10) {
            edges { node { id title } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal(issues)
    end

    test "user with no workbench access sees no issues" do
      user = insert(:user)
      project = insert(:project)
      workbench = insert(:workbench, project: project)
      insert_list(2, :issue, workbench: workbench)

      {:ok, %{data: %{"workbenchIssues" => found}}} = run_query("""
        query {
          workbenchIssues(first: 10) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> Enum.empty?()
    end
  end

  describe "recentWorkbenchJobs" do
    test "admins see recent jobs across all workbenches" do
      workbench_a = insert(:workbench)
      workbench_b = insert(:workbench)
      jobs = insert_list(2, :workbench_job, workbench: workbench_a)
              ++ insert_list(2, :workbench_job, workbench: workbench_b)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query Recent($count: Int) {
          recentWorkbenchJobs(count: $count) {
            id
          }
        }
      """, %{"count" => 10}, %{current_user: admin_user()})

      assert ids_equal(found, jobs)
    end

    test "users only see jobs for workbenches they have access to" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      jobs = insert_list(2, :workbench_job, workbench: workbench)

      other_workbench = insert(:workbench)
      insert_list(3, :workbench_job, workbench: other_workbench)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: user})

      assert ids_equal(found, jobs)
    end

    test "users with no workbench access see no jobs" do
      user = insert(:user)
      insert_list(3, :workbench_job)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: user})

      assert Enum.empty?(found)
    end

    test "users with direct read bindings on a workbench see its jobs without project access" do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      jobs = insert_list(2, :workbench_job, workbench: workbench)
      insert_list(2, :workbench_job)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: user})

      assert ids_equal(found, jobs)
    end

    test "users with direct write bindings on a workbench see its jobs without project access" do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      jobs = insert_list(2, :workbench_job, workbench: workbench)
      insert_list(2, :workbench_job)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: user})

      assert ids_equal(found, jobs)
    end

    test "users in a group bound to a workbench see its jobs without project access" do
      user = insert(:user)
      group = insert(:group)
      insert(:group_member, group: group, user: user)
      workbench = insert(:workbench, read_bindings: [%{group_id: group.id}])
      jobs = insert_list(2, :workbench_job, workbench: workbench)
      insert_list(2, :workbench_job)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: user})

      assert ids_equal(found, jobs)
    end

    test "it respects the count argument" do
      insert_list(5, :workbench_job)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query Recent($count: Int) {
          recentWorkbenchJobs(count: $count) {
            id
          }
        }
      """, %{"count" => 3}, %{current_user: admin_user()})

      assert length(found) == 3
    end

    test "it errors when more than 20 are requested" do
      insert_list(2, :workbench_job)

      {:ok, %{errors: [%{message: msg} | _]}} = run_query("""
        query Recent($count: Int) {
          recentWorkbenchJobs(count: $count) {
            id
          }
        }
      """, %{"count" => 21}, %{current_user: admin_user()})

      assert msg =~ "20"
    end

    test "it errors when less than 1 is requested" do
      {:ok, %{errors: [_ | _]}} = run_query("""
        query Recent($count: Int) {
          recentWorkbenchJobs(count: $count) {
            id
          }
        }
      """, %{"count" => 0}, %{current_user: admin_user()})
    end

    test "it defaults to returning 3 jobs" do
      insert_list(5, :workbench_job)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert length(found) == 3
    end

    test "it returns jobs ordered by most recent first" do
      jobs = for _ <- 1..3, do: insert(:workbench_job)
      expected = jobs |> Enum.reverse() |> Enum.map(& &1.id)

      {:ok, %{data: %{"recentWorkbenchJobs" => found}}} = run_query("""
        query {
          recentWorkbenchJobs {
            id
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert Enum.map(found, & &1["id"]) == expected
    end
  end

  describe "workbenchJobSearch" do
    test "it can search workbench jobs by prompt substring" do
      workbench = insert(:workbench)

      job =
        insert(:workbench_job,
          workbench: workbench,
          status: :successful,
          prompt: "investigate the Database Outage in prod",
          result: build(:workbench_job_result, conclusion: "root cause was connection pool exhaustion")
        )

      pr = insert(:pull_request,
        workbench_job: job,
        title: "fix pool size",
        url: "https://github.com/org/repo/pull/1"
      )

      insert(:workbench_job, workbench: workbench, prompt: "upgrade the cluster")
      insert(:workbench_job, prompt: "another database outage")

      {:ok, %{data: %{"workbenchJobSearch" => [found]}}} = run_query("""
        query WorkbenchJobSearch($workbenchId: ID!) {
          workbenchJobSearch(q: "database outage", workbenchId: $workbenchId, limit: 2) {
            id
            status
            prompt
            result { conclusion }
            pullRequests { title url }
          }
        }
      """, %{"workbenchId" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == job.id
      assert found["status"] == "SUCCESSFUL"
      assert found["prompt"] == "investigate the Database Outage in prod"
      assert found["result"]["conclusion"] == "root cause was connection pool exhaustion"
      assert found["pullRequests"] == [
        %{"title" => pr.title, "url" => pr.url}
      ]
    end

    test "it filters search results by status and pull request state, newest first" do
      workbench = insert(:workbench)
      job = fn status, minutes_ago ->
        insert(:workbench_job,
          workbench: workbench,
          status: status,
          prompt: "fix the outage",
          inserted_at: Timex.now() |> Timex.shift(minutes: -minutes_ago)
        )
      end

      first_ok = job.(:successful, 1)
      second_failed = job.(:failed, 2)
      second_ok = job.(:successful, 3)
      first_failed = job.(:failed, 4)
      job.(:failed, 5)
      insert(:workbench_job, workbench: workbench, status: :failed, prompt: "unrelated")
      insert(:pull_request, workbench_job: second_ok, status: :merged)

      query = """
        query WorkbenchJobSearch($workbenchId: ID!, $statuses: [WorkbenchJobStatus], $prStates: [WorkbenchJobPrState]) {
          workbenchJobSearch(q: "outage", workbenchId: $workbenchId, limit: 2, statuses: $statuses, prStates: $prStates) {
            id
          }
        }
      """

      {:ok, %{data: %{"workbenchJobSearch" => found}}} =
        run_query(query, %{"workbenchId" => workbench.id, "statuses" => ["FAILED"]}, %{current_user: admin_user()})

      assert Enum.map(found, & &1["id"]) == [second_failed.id, first_failed.id]

      {:ok, %{data: %{"workbenchJobSearch" => found}}} =
        run_query(query, %{"workbenchId" => workbench.id, "prStates" => ["MERGED"]}, %{current_user: admin_user()})

      assert Enum.map(found, & &1["id"]) == [second_ok.id]

      {:ok, %{data: %{"workbenchJobSearch" => found}}} =
        run_query(query, %{"workbenchId" => workbench.id}, %{current_user: admin_user()})

      assert Enum.map(found, & &1["id"]) == [first_ok.id, second_failed.id]
    end

    test "it filters search results by who ran them" do
      workbench = insert(:workbench)
      alice = insert(:user, name: "Alice")
      bob = insert(:user, name: "Bob")

      alice_failed = insert(:workbench_job, workbench: workbench, user: alice, status: :failed, prompt: "fix the outage")
      insert(:pull_request, workbench_job: alice_failed, status: :open)
      alice_merged = insert(:workbench_job, workbench: workbench, user: alice, status: :successful, prompt: "fix the outage")
      insert(:pull_request, workbench_job: alice_merged, status: :merged)
      bob_failed = insert(:workbench_job, workbench: workbench, user: bob, status: :failed, prompt: "fix the outage")
      insert(:workbench_job, workbench: workbench, user: alice, prompt: "unrelated")
      insert(:workbench_job, user: alice, prompt: "fix the outage")

      query = """
        query WorkbenchJobSearch($workbenchId: ID!, $userIds: [ID], $statuses: [WorkbenchJobStatus], $prStates: [WorkbenchJobPrState]) {
          workbenchJobSearch(q: "outage", workbenchId: $workbenchId, limit: 5, userIds: $userIds, statuses: $statuses, prStates: $prStates) {
            id
          }
        }
      """

      for {vars, expected} <- [
        {%{"userIds" => [alice.id]}, [alice_failed, alice_merged]},
        {%{"userIds" => [alice.id], "statuses" => ["FAILED"]}, [alice_failed]},
        {%{"userIds" => [alice.id], "prStates" => ["MERGED"]}, [alice_merged]},
        {%{"userIds" => [bob.id]}, [bob_failed]},
        {%{"userIds" => []}, []}
      ] do
        {:ok, %{data: %{"workbenchJobSearch" => found}}} =
          run_query(query, Map.put(vars, "workbenchId", workbench.id), %{current_user: admin_user()})

        assert ids_equal(found, expected)
      end
    end

    test "it matches like wildcards literally, without the vector store" do
      reject(&Console.AI.VectorStore.fetch/2)

      workbench = insert(:workbench)
      job = insert(:workbench_job, workbench: workbench, prompt: "raise cpu to 100% on node_pool")
      insert(:workbench_job, workbench: workbench, prompt: "raise cpu to 1000 on nodeXpool")

      query = """
        query WorkbenchJobSearch($workbenchId: ID!, $q: String!) {
          workbenchJobSearch(q: $q, workbenchId: $workbenchId, limit: 5) {
            id
          }
        }
      """

      for q <- ["100%", "node_pool"] do
        {:ok, %{data: %{"workbenchJobSearch" => found}}} =
          run_query(query, %{"workbenchId" => workbench.id, "q" => q}, %{current_user: admin_user()})

        assert Enum.map(found, & &1["id"]) == [job.id]
      end
    end
  end

  describe "workbench_tool" do
    test "it can fetch a workbench tool" do
      tool = insert(:workbench_tool)

      {:ok, %{data: %{"workbenchTool" => found}}} = run_query("""
        query WorkbenchTool($id: ID!) {
          workbenchTool(id: $id) {
            id
            name
            tool
          }
        }
      """, %{"id" => tool.id}, %{current_user: admin_user()})

      assert found["id"] == tool.id
      assert found["name"] == tool.name
      assert found["tool"] == to_string(tool.tool) |> String.upcase()
    end

    test "it can fetch by name" do
      tool = insert(:workbench_tool)

      {:ok, %{data: %{"workbenchTool" => found}}} = run_query("""
        query WorkbenchTool($name: String!) {
          workbenchTool(name: $name) {
            id
            name
            tool
          }
        }
      """, %{"name" => tool.name}, %{current_user: admin_user()})

      assert found["id"] == tool.id
      assert found["name"] == tool.name
    end
  end

  describe "workbench_chatbot" do
    test "it can fetch a workbench chatbot by id" do
      workbench = insert(:workbench)
      conn = insert(:chat_connection)

      bot =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          channel: "C-single-#{System.unique_integer([:positive])}"
        )

      {:ok, %{data: %{"workbenchChatbot" => found}}} = run_query("""
        query WorkbenchChatbot($id: ID!) {
          workbenchChatbot(id: $id) {
            id
            channel
            workbench { id }
            chatConnection { id }
          }
        }
      """, %{"id" => bot.id}, %{current_user: admin_user()})

      assert found["id"] == bot.id
      assert found["channel"] == bot.channel
      assert found["workbench"]["id"] == workbench.id
      assert found["chatConnection"]["id"] == conn.id
    end

    test "users without read access cannot fetch a chatbot" do
      user = insert(:user)
      bot = insert(:workbench_chatbot)

      {:ok, %{errors: [_ | _]}} = run_query("""
        query WorkbenchChatbot($id: ID!) {
          workbenchChatbot(id: $id) {
            id
          }
        }
      """, %{"id" => bot.id}, %{current_user: user})
    end
  end

  describe "eval result averages" do
    test "averageWorkbenchEvalResults respects workbench permissions and returns workbench rows" do
      user = insert(:user)
      allowed_project = insert(:project, read_bindings: [%{user_id: user.id}])
      denied_project = insert(:project)

      allowed_wb = insert(:workbench, project: allowed_project)
      denied_wb = insert(:workbench, project: denied_project)
      allowed_eval = insert(:workbench_eval, workbench: allowed_wb)
      denied_eval = insert(:workbench_eval, workbench: denied_wb)

      insert(:workbench_eval_result, workbench_eval: allowed_eval, workbench_job: insert(:workbench_job, workbench: allowed_wb), grade: 6)
      insert(:workbench_eval_result, workbench_eval: allowed_eval, workbench_job: insert(:workbench_job, workbench: allowed_wb), grade: 8)
      insert(:workbench_eval_result, workbench_eval: denied_eval, workbench_job: insert(:workbench_job, workbench: denied_wb), grade: 10)

      {:ok, %{data: %{"averageWorkbenchEvalResults" => rows}}} = run_query("""
        query AvgWorkbenchEvalResults($period: EvalResultsPeriod) {
          averageWorkbenchEvalResults(period: $period) {
            timestamp
            average
            workbench { id }
          }
        }
      """, %{"period" => "DAY"}, %{current_user: user})

      assert length(rows) == 1
      row = hd(rows)
      assert row["workbench"]["id"] == allowed_wb.id
      assert row["average"] == 7.0
      assert row["timestamp"]
    end

    test "averageWorkbenchEvalResults returns one row per time bucket per workbench" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      wb = insert(:workbench, project: project)
      eval = insert(:workbench_eval, workbench: wb)
      older = DateTime.utc_now() |> DateTime.add(-3, :day)
      newer = DateTime.utc_now() |> DateTime.add(-1, :day)

      insert(:workbench_eval_result,
        workbench_eval: eval,
        workbench_job: insert(:workbench_job, workbench: wb),
        grade: 4,
        inserted_at: older,
        updated_at: older
      )

      insert(:workbench_eval_result,
        workbench_eval: eval,
        workbench_job: insert(:workbench_job, workbench: wb),
        grade: 8,
        inserted_at: newer,
        updated_at: newer
      )

      {:ok, %{data: %{"averageWorkbenchEvalResults" => rows}}} = run_query("""
        query AvgWorkbenchEvalResults($period: EvalResultsPeriod) {
          averageWorkbenchEvalResults(period: $period) {
            timestamp
            average
            workbench { id }
          }
        }
      """, %{"period" => "DAY"}, %{current_user: user})

      assert length(rows) == 2
      assert Enum.all?(rows, &(&1["workbench"]["id"] == wb.id))
      averages = rows |> Enum.map(& &1["average"]) |> Enum.sort()
      assert averages == [4.0, 8.0]
    end

    test "averageEvalResults returns global averages by period" do
      wb1 = insert(:workbench)
      wb2 = insert(:workbench)
      eval1 = insert(:workbench_eval, workbench: wb1)
      eval2 = insert(:workbench_eval, workbench: wb2)

      insert(:workbench_eval_result, workbench_eval: eval1, workbench_job: insert(:workbench_job, workbench: wb1), grade: 4)
      insert(:workbench_eval_result, workbench_eval: eval2, workbench_job: insert(:workbench_job, workbench: wb2), grade: 10)

      {:ok, %{data: %{"averageEvalResults" => rows}}} = run_query("""
        query AvgEvalResults($period: EvalResultsPeriod) {
          averageEvalResults(period: $period) {
            timestamp
            average
          }
        }
      """, %{"period" => "DAY"}, %{current_user: admin_user()})

      assert length(rows) == 1
      row = hd(rows)
      assert row["average"] == 7.0
      assert row["timestamp"]
    end
  end

  describe "workbenchUsage" do
    test "aggregates usage and treats null or missing usage fields as zero" do
      workbench = insert(:workbench)
      timestamp = DateTime.new!(Date.add(Date.utc_today(), -1), ~T[10:00:00], "Etc/UTC")

      insert(:workbench_job,
        workbench: workbench,
        usage: %{
          input_tokens: 10,
          output_tokens: 5,
          total_tokens: 15,
          cached_tokens: 50,
          total_cost: 0.25
        },
        inserted_at: timestamp,
        updated_at: timestamp
      )

      insert(:workbench_job,
        workbench: workbench,
        usage: %{input_tokens: 2},
        inserted_at: timestamp,
        updated_at: timestamp
      )

      insert(:workbench_job,
        workbench: workbench,
        usage: nil,
        inserted_at: timestamp,
        updated_at: timestamp
      )

      {:ok, %{data: %{"workbenchUsage" => [row]}}} = run_query("""
        query WorkbenchUsage($period: EvalResultsPeriod) {
          workbenchUsage(period: $period) {
            timestamp
            inputTokens
            outputTokens
            totalTokens
            totalCost
            workbench { id }
          }
        }
      """, %{"period" => "DAY"}, %{current_user: admin_user()})

      assert row["workbench"]["id"] == workbench.id
      assert row["inputTokens"] == 12
      assert row["outputTokens"] == 5
      assert row["totalTokens"] == 67
      assert row["totalCost"] == 0.25
      assert row["timestamp"]
    end

    test "aggregates jobs into the correct day buckets" do
      workbench = insert(:workbench)
      older = DateTime.new!(Date.add(Date.utc_today(), -3), ~T[10:00:00], "Etc/UTC")
      newer = DateTime.new!(Date.add(Date.utc_today(), -1), ~T[10:00:00], "Etc/UTC")

      insert(:workbench_job,
        workbench: workbench,
        usage: %{input_tokens: 4, output_tokens: 2, total_cost: 0.1},
        inserted_at: older,
        updated_at: older
      )

      insert(:workbench_job,
        workbench: workbench,
        usage: %{input_tokens: 5, output_tokens: 3, total_cost: 0.2},
        inserted_at: newer,
        updated_at: newer
      )

      insert(:workbench_job,
        workbench: workbench,
        usage: %{input_tokens: 7, output_tokens: 11, total_cost: 0.4},
        inserted_at: newer,
        updated_at: newer
      )

      {:ok, %{data: %{"workbenchUsage" => rows}}} = run_query("""
        query WorkbenchUsage($period: EvalResultsPeriod) {
          workbenchUsage(period: $period) {
            inputTokens
            outputTokens
            totalCost
            workbench { id }
          }
        }
      """, %{"period" => "DAY"}, %{current_user: admin_user()})

      assert length(rows) == 2
      assert Enum.all?(rows, &(&1["workbench"]["id"] == workbench.id))
      assert Enum.map(rows, & &1["inputTokens"]) |> Enum.sort() == [4, 12]
      assert Enum.map(rows, & &1["outputTokens"]) |> Enum.sort() == [2, 14]
      total_costs = Enum.map(rows, & &1["totalCost"]) |> Enum.sort()
      assert_in_delta Enum.at(total_costs, 0), 0.1, 0.001
      assert_in_delta Enum.at(total_costs, 1), 0.6, 0.001
    end

    test "returns separate aggregates for multiple workbenches and respects project filters" do
      project = insert(:project)
      other_project = insert(:project)
      workbench_a = insert(:workbench, project: project)
      workbench_b = insert(:workbench, project: project)
      workbench_c = insert(:workbench, project: other_project)
      timestamp = DateTime.new!(Date.add(Date.utc_today(), -1), ~T[10:00:00], "Etc/UTC")

      insert(:workbench_job,
        workbench: workbench_a,
        usage: %{input_tokens: 3, output_tokens: 4, total_cost: 0.3},
        inserted_at: timestamp,
        updated_at: timestamp
      )

      insert(:workbench_job,
        workbench: workbench_b,
        usage: %{input_tokens: 7, output_tokens: 8, total_cost: 0.7},
        inserted_at: timestamp,
        updated_at: timestamp
      )

      insert(:workbench_job,
        workbench: workbench_c,
        usage: %{input_tokens: 11, output_tokens: 12, total_cost: 1.1},
        inserted_at: timestamp,
        updated_at: timestamp
      )

      {:ok, %{data: %{"workbenchUsage" => rows}}} = run_query("""
        query WorkbenchUsage($period: EvalResultsPeriod, $projectId: ID!) {
          workbenchUsage(period: $period, projectId: $projectId) {
            inputTokens
            outputTokens
            totalCost
            workbench { id }
          }
        }
      """, %{"period" => "DAY", "projectId" => project.id}, %{current_user: admin_user()})

      assert length(rows) == 2
      assert ids_equal(Enum.map(rows, & &1["workbench"]), [workbench_a, workbench_b])

      usage_by_workbench = Map.new(rows, fn row ->
        {row["workbench"]["id"], {row["inputTokens"], row["outputTokens"], row["totalCost"]}}
      end)

      assert usage_by_workbench[workbench_a.id] == {3, 4, 0.3}
      assert usage_by_workbench[workbench_b.id] == {7, 8, 0.7}
      refute Map.has_key?(usage_by_workbench, workbench_c.id)
    end
  end

  describe "workbench pull request metrics" do
    test "workbenchPullRequests respects workbench permissions" do
      user = insert(:user)
      allowed_project = insert(:project, read_bindings: [%{user_id: user.id}])
      denied_project = insert(:project)

      allowed_wb = insert(:workbench, project: allowed_project)
      denied_wb = insert(:workbench, project: denied_project)

      job_allowed = insert(:workbench_job, workbench: allowed_wb)
      job_denied = insert(:workbench_job, workbench: denied_wb)

      insert(:pull_request, workbench_job: job_allowed, workbench: job_allowed.workbench, status: :merged)
      insert(:pull_request, workbench_job: job_allowed, workbench: job_allowed.workbench, status: :closed)
      insert(:pull_request, workbench_job: job_denied, workbench: job_denied.workbench, status: :merged)

      {:ok, %{data: %{"workbenchPullRequests" => total}}} = run_query("""
        query {
          workbenchPullRequests
        }
      """, %{}, %{current_user: user})

      assert total == 3
    end

    test "workbenchAggregates returns merged PR stats and average eval grade" do
      wb = insert(:workbench)
      job = insert(:workbench_job, workbench: wb)
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :merged)
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :closed)

      eval = insert(:workbench_eval, workbench: wb)
      insert(:workbench_eval_result,
        workbench_eval: eval,
        workbench_job: job,
        grade: 6
      )
      insert(:workbench_eval_result,
        workbench_eval: eval,
        workbench_job: insert(:workbench_job, workbench: wb),
        grade: 10
      )

      {:ok, %{data: %{"workbenchAggregates" => agg}}} = run_query("""
        query {
          workbenchAggregates {
            pullRequests
            pullRequestMergeRate
            evalResults
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert agg["pullRequests"] == 1
      assert agg["pullRequestMergeRate"] == 0.5
      assert agg["evalResults"] == 8.0
    end

    test "workbenchAggregates estimates hours saved and tokens, scoped by project" do
      project = insert(:project)
      wb = insert(:workbench, project: project)
      job = insert(:workbench_job,
        workbench: wb,
        usage: %{input_tokens: 10, output_tokens: 5, total_tokens: 15, cached_tokens: 50}
      )
      insert(:workbench_job, workbench: wb, usage: %{total_tokens: 100})

      difficulty = &%Console.Schema.PullRequest.Difficulty{type: &1, lines: &2}
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :merged, difficulty: difficulty.(:gitops, 300))
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :merged, difficulty: difficulty.(:application, 100))
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :merged, difficulty: difficulty.(:configuration, 4))
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :merged)
      insert(:pull_request, workbench_job: job, workbench: job.workbench, status: :closed, difficulty: difficulty.(:application, 1000))
      # a devbox PR, linked only by workbench
      insert(:pull_request, workbench: wb, status: :merged, difficulty: difficulty.(:gitops, 150))

      other = insert(:workbench_job, usage: %{total_tokens: 1000})
      insert(:pull_request, workbench_job: other, workbench: other.workbench, status: :merged, difficulty: difficulty.(:application, 1000))

      {:ok, %{data: %{"workbenchAggregates" => agg}}} = run_query("""
        query Aggregates($projectId: ID) {
          workbenchAggregates(projectId: $projectId) {
            pullRequests
            hoursSaved
            totalTokens
          }
        }
      """, %{"projectId" => project.id}, %{current_user: admin_user()})

      assert agg["pullRequests"] == 5
      assert agg["hoursSaved"] == 5.25
      assert agg["totalTokens"] == 165
    end

    test "workbenchAggregates keeps counting pull requests after their job is pruned" do
      wb = insert(:workbench)
      job = insert(:workbench_job, workbench: wb)
      insert(:pull_request, workbench_job: job, workbench: wb, status: :merged)
      insert(:pull_request, workbench: wb, status: :merged)

      Console.Repo.delete!(job)

      {:ok, %{data: %{"workbenchAggregates" => agg}}} = run_query("""
        query { workbenchAggregates { pullRequests } }
      """, %{}, %{current_user: admin_user()})

      assert agg["pullRequests"] == 2
    end

    test "hours saved and merge rates survive job pruning and bucket by the PR's date" do
      wb = insert(:workbench)
      job_at = Timex.now() |> Timex.shift(days: -5)
      pr_at = Timex.now() |> Timex.shift(days: -2)
      job = insert(:workbench_job, workbench: wb, inserted_at: job_at)

      difficulty = %Console.Schema.PullRequest.Difficulty{type: :gitops, lines: 300}
      insert(:pull_request, workbench_job: job, workbench: wb, status: :merged, difficulty: difficulty, inserted_at: pr_at)
      insert(:pull_request, workbench_job: job, workbench: wb, status: :closed, inserted_at: pr_at)

      Console.Repo.delete!(job)

      {:ok, %{data: %{"workbenchAggregates" => agg}}} = run_query("""
        query { workbenchAggregates { pullRequests hoursSaved } }
      """, %{}, %{current_user: admin_user()})

      assert agg["pullRequests"] == 1
      assert agg["hoursSaved"] == 2.0

      {:ok, %{data: %{"workbenchPrMergeRates" => [global]}}} = run_query("""
        query { workbenchPrMergeRates(period: DAY) { timestamp merge_rate } }
      """, %{}, %{current_user: admin_user()})

      {:ok, %{data: %{"workbenchPrMergeRatesByWorkbench" => [by_wb]}}} = run_query("""
        query { workbenchPrMergeRatesByWorkbench(period: DAY) { timestamp merge_rate workbench { id } } }
      """, %{}, %{current_user: admin_user()})

      expected = DateTime.to_date(pr_at)

      for row <- [global, by_wb] do
        assert row["merge_rate"] == 0.5
        {:ok, ts, _} = DateTime.from_iso8601(row["timestamp"])
        assert DateTime.to_date(ts) == expected
      end

      assert by_wb["workbench"]["id"] == wb.id
    end

    test "workbenchAggregates only includes workbenches the user can read" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      readable = insert(:workbench_job, workbench: insert(:workbench, project: project))
      insert(:pull_request, workbench_job: readable, workbench: readable.workbench, status: :merged)
      other = insert(:workbench_job)
      insert(:pull_request, workbench_job: other, workbench: other.workbench, status: :merged)

      {:ok, %{data: %{"workbenchAggregates" => agg}}} = run_query("""
        query { workbenchAggregates { pullRequests totalTokens } }
      """, %{}, %{current_user: user})

      assert agg["pullRequests"] == 1
      assert agg["totalTokens"] == 0
    end

    test "workbenchPrMergeRates returns global merge rate buckets" do
      wb1 = insert(:workbench)
      wb2 = insert(:workbench)
      job1 = insert(:workbench_job, workbench: wb1)
      job2 = insert(:workbench_job, workbench: wb2)

      insert(:pull_request, workbench_job: job1, workbench: job1.workbench, status: :merged)
      insert(:pull_request, workbench_job: job2, workbench: job2.workbench, status: :closed)

      {:ok, %{data: %{"workbenchPrMergeRates" => rows}}} = run_query("""
        query WorkbenchPrMergeRates($period: EvalResultsPeriod) {
          workbenchPrMergeRates(period: $period) {
            timestamp
            merge_rate
          }
        }
      """, %{"period" => "DAY"}, %{current_user: admin_user()})

      assert length(rows) == 1
      row = hd(rows)
      assert row["merge_rate"] == 0.5
      assert row["timestamp"]
    end

    test "workbenchPullRequestMergeRatesByWorkbench respects workbench permissions" do
      user = insert(:user)
      allowed_project = insert(:project, read_bindings: [%{user_id: user.id}])
      denied_project = insert(:project)

      allowed_wb = insert(:workbench, project: allowed_project)
      denied_wb = insert(:workbench, project: denied_project)

      job_allowed = insert(:workbench_job, workbench: allowed_wb)
      job_denied = insert(:workbench_job, workbench: denied_wb)

      insert(:pull_request, workbench_job: job_allowed, workbench: job_allowed.workbench, status: :merged)
      insert(:pull_request, workbench_job: job_denied, workbench: job_denied.workbench, status: :merged)

      {:ok, %{data: %{"workbenchPrMergeRatesByWorkbench" => rows}}} = run_query("""
        query WorkbenchPrMergeRatesByWb($period: EvalResultsPeriod) {
          workbenchPrMergeRatesByWorkbench(period: $period) {
            timestamp
            merge_rate
            workbench { id }
          }
        }
      """, %{"period" => "DAY"}, %{current_user: user})

      assert length(rows) == 1
      row = hd(rows)
      assert row["workbench"]["id"] == allowed_wb.id
      assert row["merge_rate"] == 1.0
      assert row["timestamp"]
    end
  end

  describe "workbenchMcpApproval" do
    test "workbench writers can see an approval and what it would run" do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      requester = insert(:user)
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{
        tool: "exec_k8s_pod",
        arguments: %{"command" => "ls"},
        explanation: "look around"
      }, workbench, requester)

      {:ok, %{data: %{"workbenchMcpApproval" => found}}} = run_query("""
        query Approval($id: ID!) {
          workbenchMcpApproval(id: $id) { id tool arguments explanation status user { id } workbench { id } }
        }
      """, %{"id" => approval.id}, %{current_user: user})

      assert found["id"] == approval.id
      assert found["tool"] == "exec_k8s_pod"
      assert found["arguments"] == %{"command" => "ls"}
      assert found["explanation"] == "look around"
      assert found["status"] == "PENDING"
      assert found["user"]["id"] == requester.id
      assert found["workbench"]["id"] == workbench.id
    end

    test "readers can't see it" do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{tool: "exec_k8s_pod"}, workbench, insert(:user))

      {:ok, %{errors: [_ | _]}} = run_query("""
        query Approval($id: ID!) {
          workbenchMcpApproval(id: $id) { id }
        }
      """, %{"id" => approval.id}, %{current_user: user})
    end
  end
end
