defmodule Console.GraphQl.Deployments.WorkbenchMutationsTest do
  use Console.DataCase, async: true
  use Mimic
  alias CloudQuery.Client
  alias Toolquery.{InvokeLambdaInput, InvokeLambdaOutput, ToolQuery.Stub}

  @http_tool_attrs %{
    "name" => "my_http_tool",
    "tool" => "HTTP",
    "projectId" => nil,
    "configuration" => %{
      "http" => %{
        "url" => "https://example.com",
        "method" => "POST",
        "headers" => [],
        "body" => "{}",
        "input_schema" => JSON.encode!(%{"type" => "object", "properties" => %{}, "required" => []})
      }
    }
  }

  describe "createWorkbench" do
    test "it can create a workbench" do
      project = insert(:project)

      {:ok, %{data: %{"createWorkbench" => workbench}}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
            description
          }
        }
      """, %{"attributes" => %{"name" => "test-workbench", "description" => "A test", "projectId" => project.id}}, %{current_user: admin_user()})

      assert workbench["name"] == "test-workbench"
      assert workbench["description"] == "A test"
    end

    test "it can create a workbench with configuration" do
      project = insert(:project)
      attrs = %{
        "name" => "configured-workbench",
        "projectId" => project.id,
        "configuration" => %{
          "infrastructure" => %{
            "selfService" => true,
            "services" => true,
            "stacks" => true,
            "kubernetes" => false
          },
          "coding" => %{"mode" => "ANALYZE", "repositories" => ["repo1", "repo2"]}
        }
      }

      {:ok, %{data: %{"createWorkbench" => workbench}}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
            configuration {
              infrastructure { selfService services stacks kubernetes }
              coding { mode repositories }
            }
          }
        }
      """, %{"attributes" => attrs}, %{current_user: admin_user()})

      assert workbench["name"] == "configured-workbench"
      assert workbench["configuration"]["infrastructure"]["selfService"] == true
      assert workbench["configuration"]["infrastructure"]["services"] == true
      assert workbench["configuration"]["infrastructure"]["stacks"] == true
      assert workbench["configuration"]["infrastructure"]["kubernetes"] == false
      assert workbench["configuration"]["coding"]["mode"] == "ANALYZE"
      assert workbench["configuration"]["coding"]["repositories"] == ["repo1", "repo2"]
    end

    test "it can create a workbench with tool associations (tools are set on workbench, not on tool)" do
      project = insert(:project)
      tool1 = insert(:workbench_tool, project: project, name: "gql_tool_a")
      tool2 = insert(:workbench_tool, project: project, name: "gql_tool_b")
      attrs = %{
        "name" => "workbench-with-tools",
        "projectId" => project.id,
        "toolAssociations" => [%{"toolId" => tool1.id}, %{"toolId" => tool2.id}]
      }

      {:ok, %{data: %{"createWorkbench" => workbench}}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
            tools { id name }
          }
        }
      """, %{"attributes" => attrs}, %{current_user: admin_user()})

      assert workbench["name"] == "workbench-with-tools"
      assert length(workbench["tools"]) == 2
      assert ids_equal(workbench["tools"], [tool1, tool2])
    end

    test "project writers can create a workbench" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, %{data: %{"createWorkbench" => workbench}}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
            project { id }
          }
        }
      """, %{"attributes" => %{"name" => "writer-workbench", "projectId" => project.id}}, %{current_user: user})

      assert workbench["name"] == "writer-workbench"
      assert workbench["project"]["id"] == project.id
    end

    test "project readers cannot create a workbench" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
          }
        }
      """, %{"attributes" => %{"name" => "reader-workbench", "projectId" => project.id}}, %{current_user: user})
    end

    test "fails when name is missing (required)" do
      project = insert(:project)

      {:ok, %{errors: [error | _]}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
          }
        }
      """, %{"attributes" => %{"description" => "No name", "projectId" => project.id}}, %{current_user: admin_user()})

      assert error.message =~ "name"
    end

    test "fails when name is duplicate (unique)" do
      project = insert(:project)
      insert(:workbench, project: project, name: "taken-name")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation WorkbenchCreate($attributes: WorkbenchAttributes!) {
          createWorkbench(attributes: $attributes) {
            id
            name
          }
        }
      """, %{"attributes" => %{"name" => "taken-name", "projectId" => project.id}}, %{current_user: admin_user()})
    end
  end

  describe "updateWorkbench" do
    test "it can update a workbench" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"updateWorkbench" => updated}}} = run_query("""
        mutation WorkbenchUpdate($id: ID!, $attributes: WorkbenchAttributes!) {
          updateWorkbench(id: $id, attributes: $attributes) {
            id
            name
            description
          }
        }
      """, %{
        "id" => workbench.id,
        "attributes" => %{"name" => workbench.name, "description" => "Updated description"}
      }, %{current_user: admin_user()})

      assert updated["id"] == workbench.id
      assert updated["description"] == "Updated description"
    end

    test "it can update a workbench with configuration" do
      workbench = insert(:workbench)
      attrs = %{
        "name" => workbench.name,
        "configuration" => %{
          "infrastructure" => %{
            "selfService" => true,
            "services" => false,
            "stacks" => true,
            "kubernetes" => true
          },
          "coding" => %{"mode" => "WRITE", "repositories" => ["single-repo"]}
        }
      }

      {:ok, %{data: %{"updateWorkbench" => updated}}} = run_query("""
        mutation WorkbenchUpdate($id: ID!, $attributes: WorkbenchAttributes!) {
          updateWorkbench(id: $id, attributes: $attributes) {
            id
            configuration {
              infrastructure { selfService services stacks kubernetes }
              coding { mode repositories }
            }
          }
        }
      """, %{"id" => workbench.id, "attributes" => attrs}, %{current_user: admin_user()})

      assert updated["id"] == workbench.id
      assert updated["configuration"]["infrastructure"]["selfService"] == true
      assert updated["configuration"]["infrastructure"]["services"] == false
      assert updated["configuration"]["infrastructure"]["stacks"] == true
      assert updated["configuration"]["infrastructure"]["kubernetes"] == true
      assert updated["configuration"]["coding"]["mode"] == "WRITE"
      assert updated["configuration"]["coding"]["repositories"] == ["single-repo"]
    end

    test "it can update a workbench with tool associations (tools are set on workbench, not on tool)" do
      workbench = insert(:workbench)
      tool1 = insert(:workbench_tool, project: workbench.project, name: "update_tool_a")
      tool2 = insert(:workbench_tool, project: workbench.project, name: "update_tool_b")
      attrs = %{
        "name" => workbench.name,
        "toolAssociations" => [%{"toolId" => tool1.id}, %{"toolId" => tool2.id}]
      }

      {:ok, %{data: %{"updateWorkbench" => updated}}} = run_query("""
        mutation WorkbenchUpdate($id: ID!, $attributes: WorkbenchAttributes!) {
          updateWorkbench(id: $id, attributes: $attributes) {
            id
            tools { id name }
          }
        }
      """, %{"id" => workbench.id, "attributes" => attrs}, %{current_user: admin_user()})

      assert updated["id"] == workbench.id
      assert length(updated["tools"]) == 2
      assert ids_equal(updated["tools"], [tool1, tool2])
    end
  end

  describe "forkWorkbench" do
    test "it can fork a workbench" do
      workbench = insert(:workbench)
      tool = insert(:workbench_tool)
      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      {:ok, %{data: %{"forkWorkbench" => found}}} = run_query("""
        mutation WorkbenchFork($id: ID!, $name: String!) {
          forkWorkbench(id: $id, name: $name) {
            id
            name
            tools { id }
          }
        }
      """, %{"id" => workbench.id, "name" => "forked"}, %{current_user: admin_user()})

      refute found["id"] == workbench.id
      assert found["name"] == "forked"
      assert Enum.map(found["tools"], & &1["id"]) == [tool.id]
      assert refetch(workbench)
    end
  end

  describe "deleteWorkbench" do
    test "it can delete a workbench" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"deleteWorkbench" => found}}} = run_query("""
        mutation WorkbenchDelete($id: ID!) {
          deleteWorkbench(id: $id) {
            id
          }
        }
      """, %{"id" => workbench.id}, %{current_user: admin_user()})

      assert found["id"] == workbench.id
      refute refetch(workbench)
    end
  end

  describe "createWorkbenchTool" do
    test "it can create a workbench tool" do
      project = insert(:project)
      attrs =
        @http_tool_attrs
        |> Map.put("projectId", project.id)
        |> put_in(["configuration", "http", "function"], true)

      {:ok, %{data: %{"createWorkbenchTool" => tool}}} = run_query("""
        mutation WorkbenchToolCreate($attributes: WorkbenchToolAttributes!) {
          createWorkbenchTool(attributes: $attributes) {
            id
            name
            tool
            configuration { http { function } }
          }
        }
      """, %{"attributes" => attrs}, %{current_user: admin_user()})

      assert tool["name"] == "my_http_tool"
      assert tool["tool"] == "HTTP"
      assert get_in(tool, ["configuration", "http", "function"]) == true
    end

    test "it can create function workbench tools with configuration" do
      project = insert(:project)
      cloud_connection = insert(:cloud_connection)
      input_schema = %{"type" => "object", "properties" => %{}, "required" => []}

      cases = [
        {
          "lambda_tool",
          "LAMBDA",
          %{
            "lambda" => %{
              "lambdaArn" => "arn:aws:lambda:us-east-1:123456789012:function:plural-workbench-tool",
              "description" => "Invoke the Plural workbench Lambda function",
              "inputSchema" => JSON.encode!(input_schema)
            }
          },
          ["lambda", "lambdaArn", "Invoke the Plural workbench Lambda function"]
        },
        {
          "cloud_run_tool",
          "CLOUD_RUN",
          %{
            "cloudRun" => %{
              "identifier" => "projects/plural/locations/us-central1/services/workbench-tool",
              "description" => "Invoke the Plural workbench Cloud Run service",
              "inputSchema" => JSON.encode!(input_schema)
            }
          },
          ["cloudRun", "identifier", "Invoke the Plural workbench Cloud Run service"]
        },
        {
          "azure_function_tool",
          "AZURE_FUNCTION",
          %{
            "azureFunction" => %{
              "identifier" => "projects/plural/locations/us-central1/functions/workbench-tool",
              "description" => "Invoke the Plural workbench Azure Function",
              "inputSchema" => JSON.encode!(input_schema)
            }
          },
          ["azureFunction", "identifier", "Invoke the Plural workbench Azure Function"]
        }
      ]

      for {name, tool_type, configuration, [config_key, identifier_key, description]} <- cases do
        {:ok, %{data: %{"createWorkbenchTool" => tool}}} = run_query("""
          mutation WorkbenchToolCreate($attributes: WorkbenchToolAttributes!) {
            createWorkbenchTool(attributes: $attributes) {
              id
              name
              tool
              categories
              configuration {
                lambda { lambdaArn description inputSchema }
                cloudRun { identifier description inputSchema }
                azureFunction { identifier description inputSchema }
              }
            }
          }
        """, %{
          "attributes" => %{
            "name" => name,
            "tool" => tool_type,
            "projectId" => project.id,
            "cloudConnectionId" => cloud_connection.id,
            "configuration" => configuration
          }
        }, %{current_user: admin_user()})

        assert tool["name"] == name
        assert tool["tool"] == tool_type
        assert tool["categories"] == ["FUNCTION"]
        assert get_in(tool, ["configuration", config_key, identifier_key])
        assert get_in(tool, ["configuration", config_key, "description"]) == description
        assert get_in(tool, ["configuration", config_key, "inputSchema"]) == input_schema
      end
    end

    test "function workbench tool descriptions are required" do
      project = insert(:project)
      cloud_connection = insert(:cloud_connection)
      input_schema = JSON.encode!(%{"type" => "object", "properties" => %{}, "required" => []})

      cases = [
        {
          "lambda_tool_without_description",
          "LAMBDA",
          %{
            "lambda" => %{
              "lambdaArn" => "arn:aws:lambda:us-east-1:123456789012:function:plural-workbench-tool",
              "inputSchema" => input_schema
            }
          }
        },
        {
          "cloud_run_tool_without_description",
          "CLOUD_RUN",
          %{
            "cloudRun" => %{
              "identifier" => "projects/plural/locations/us-central1/services/workbench-tool",
              "inputSchema" => input_schema
            }
          }
        },
        {
          "azure_function_tool_without_description",
          "AZURE_FUNCTION",
          %{
            "azureFunction" => %{
              "identifier" => "projects/plural/locations/us-central1/functions/workbench-tool",
              "inputSchema" => input_schema
            }
          }
        }
      ]

      for {name, tool_type, configuration} <- cases do
        {:ok, %{errors: [error | _]}} = run_query("""
          mutation WorkbenchToolCreate($attributes: WorkbenchToolAttributes!) {
            createWorkbenchTool(attributes: $attributes) {
              id
            }
          }
        """, %{
          "attributes" => %{
            "name" => name,
            "tool" => tool_type,
            "projectId" => project.id,
            "cloudConnectionId" => cloud_connection.id,
            "configuration" => configuration
          }
        }, %{current_user: admin_user()})

        assert error.message =~ "description"
      end
    end

    test "project writers can create a tool" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      attrs = Map.put(@http_tool_attrs, "projectId", project.id)

      {:ok, %{data: %{"createWorkbenchTool" => tool}}} = run_query("""
        mutation WorkbenchToolCreate($attributes: WorkbenchToolAttributes!) {
          createWorkbenchTool(attributes: $attributes) {
            id
            name
            project { id }
          }
        }
      """, %{"attributes" => attrs}, %{current_user: user})

      assert tool["name"] == "my_http_tool"
      assert tool["project"]["id"] == project.id
    end

    test "project readers cannot create a tool" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      attrs = Map.put(@http_tool_attrs, "projectId", project.id)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation WorkbenchToolCreate($attributes: WorkbenchToolAttributes!) {
          createWorkbenchTool(attributes: $attributes) {
            id
            name
          }
        }
      """, %{"attributes" => attrs}, %{current_user: user})
    end

    test "it persists read and write bindings on create" do
      project = insert(:project)
      reader = insert(:user)
      writer = insert(:user)

      attrs =
        @http_tool_attrs
        |> Map.put("projectId", project.id)
        |> Map.put("readBindings", [%{"userId" => reader.id}])
        |> Map.put("writeBindings", [%{"userId" => writer.id}])

      {:ok, %{data: %{"createWorkbenchTool" => tool}}} = run_query("""
        mutation WorkbenchToolCreate($attributes: WorkbenchToolAttributes!) {
          createWorkbenchTool(attributes: $attributes) {
            id
            readBindings { user { id } }
            writeBindings { user { id } }
          }
        }
      """, %{"attributes" => attrs}, %{current_user: admin_user()})

      assert [read_binding] = tool["readBindings"]
      assert [write_binding] = tool["writeBindings"]
      assert read_binding["user"]["id"] == reader.id
      assert write_binding["user"]["id"] == writer.id

      persisted =
        Console.Repo.get(Console.Schema.WorkbenchTool, tool["id"])
        |> Console.Repo.preload([:read_bindings, :write_bindings])

      assert [db_read] = persisted.read_bindings
      assert [db_write] = persisted.write_bindings
      assert db_read.user_id == reader.id
      assert db_write.user_id == writer.id
    end
  end

  describe "updateWorkbenchTool" do
    test "it can update a workbench tool" do
      tool = insert(:workbench_tool)
      attrs = %{
        "name" => tool.name,
        "tool" => "HTTP",
        "projectId" => tool.project_id,
        "configuration" => %{
          "http" => %{
            "url" => "https://updated.com",
            "method" => "GET",
            "headers" => [],
            "body" => "",
            "input_schema" => JSON.encode!(%{"type" => "object", "properties" => %{}, "required" => []})
          }
        }
      }

      {:ok, %{data: %{"updateWorkbenchTool" => updated}}} = run_query("""
        mutation WorkbenchToolUpdate($id: ID!, $attributes: WorkbenchToolAttributes!) {
          updateWorkbenchTool(id: $id, attributes: $attributes) {
            id
            name
          }
        }
      """, %{"id" => tool.id, "attributes" => attrs}, %{current_user: admin_user()})

      assert updated["id"] == tool.id
      assert updated["name"] == tool.name
    end

    test "secret http headers are obfuscated, and keep their value when sent back obfuscated" do
      tool = insert(:workbench_tool)
      update = fn headers ->
        run_query("""
          mutation WorkbenchToolUpdate($id: ID!, $attributes: WorkbenchToolAttributes!) {
            updateWorkbenchTool(id: $id, attributes: $attributes) {
              configuration { http { headers { name value secret } } }
            }
          }
        """, %{"id" => tool.id, "attributes" => %{
          "name" => tool.name,
          "tool" => "HTTP",
          "projectId" => tool.project_id,
          "configuration" => %{"http" => %{
            "url" => "https://updated.com",
            "method" => "GET",
            "headers" => headers,
            "inputSchema" => JSON.encode!(%{"type" => "object", "properties" => %{}, "required" => []})
          }}
        }}, %{current_user: admin_user()})
      end
      raw = fn -> Console.Repo.get(Console.Schema.WorkbenchTool, tool.id).configuration.http.headers end
      stored = fn -> Enum.map(raw.(), &%{&1 | value: Console.Schema.WorkbenchTool.header_value(&1)}) end

      {:ok, %{data: %{"updateWorkbenchTool" => updated}}} = update.([
        %{"name" => "Authorization", "value" => "Bearer key"},
        %{"name" => "Accept", "value" => "application/json", "secret" => false}
      ])

      assert updated["configuration"]["http"]["headers"] == [
        %{"name" => "Authorization", "value" => "*****", "secret" => true},
        %{"name" => "Accept", "value" => "application/json", "secret" => false}
      ]

      # secret values are only kept encrypted, the rest in plain text
      assert [
        %{name: "Authorization", value: nil, value_secret: "Bearer key"},
        %{name: "Accept", value: "application/json", value_secret: nil}
      ] = raw.()
      assert %{rows: [[json]]} = Console.Repo.query!("SELECT configuration::text FROM workbench_tools WHERE id = $1", [Ecto.UUID.dump!(tool.id)])
      refute json =~ "Bearer key"

      # what the ui sends back after reading the tool
      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.(updated["configuration"]["http"]["headers"])
      assert [%{name: "Authorization", value: "Bearer key", secret: true}, %{value: "application/json"}] = stored.()

      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "Authorization", "value" => "Bearer new"}])
      assert [%{value: "Bearer new"}] = stored.()

      # unmarking a header as secret moves its value back to plain text
      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "Authorization", "value" => "*****", "secret" => false}])
      assert [%{value: "Bearer new", value_secret: nil, secret: false}] = raw.()
      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "Authorization", "value" => "Bearer new"}])
      assert [%{value: nil, value_secret: "Bearer new"}] = raw.()

      # repeated headers keep their own values, matched by occurrence
      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "X-Tag", "value" => "one"}, %{"name" => "X-Tag", "value" => "two"}])
      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "X-Tag", "value" => "*****"}, %{"name" => "X-Tag", "value" => "*****"}])
      assert [%{value: "one"}, %{value: "two"}] = stored.()
      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "X-Tag", "value" => "new"}, %{"name" => "X-Tag", "value" => "*****"}])
      assert [%{value: "new"}, %{value: "two"}] = stored.()

      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = update.([%{"name" => "Authorization", "value" => "Bearer new"}])

      # an obfuscated value with nothing stored to keep is refused, never saved as the value
      {:ok, %{errors: [_ | _]}} = update.([%{"name" => "X-Api-Key", "value" => "*****"}])
      assert [%{name: "Authorization", value: "Bearer new"}] = stored.()
    end

    test "secret http headers stored in plain text before encryption are encrypted on their next save" do
      tool = insert(:workbench_tool, configuration: %{http: %{
        url: "https://example.com",
        method: :get,
        input_schema: %{"type" => "object"},
        headers: [%{name: "Authorization", value: "Bearer legacy", secret: nil}]
      }})
      assert [%{value: "Bearer legacy"} = header] = refetch(tool).configuration.http.headers
      assert Console.Schema.WorkbenchTool.header_value(header) == "Bearer legacy"

      {:ok, %{data: %{"updateWorkbenchTool" => _}}} = run_query("""
        mutation WorkbenchToolUpdate($id: ID!, $attributes: WorkbenchToolAttributes!) {
          updateWorkbenchTool(id: $id, attributes: $attributes) { id }
        }
      """, %{"id" => tool.id, "attributes" => %{
        "name" => tool.name,
        "tool" => "HTTP",
        "projectId" => tool.project_id,
        "configuration" => %{"http" => %{
          "url" => "https://example.com",
          "method" => "GET",
          "headers" => [%{"name" => "Authorization", "value" => "*****"}],
          "inputSchema" => JSON.encode!(%{"type" => "object", "properties" => %{}, "required" => []})
        }}
      }}, %{current_user: admin_user()})

      assert [%{value: nil, value_secret: "Bearer legacy", secret: true}] = refetch(tool).configuration.http.headers
    end
  end

  describe "deleteWorkbenchTool" do
    test "it can delete a workbench tool" do
      tool = insert(:workbench_tool)

      {:ok, %{data: %{"deleteWorkbenchTool" => found}}} = run_query("""
        mutation WorkbenchToolDelete($id: ID!) {
          deleteWorkbenchTool(id: $id) {
            id
          }
        }
      """, %{"id" => tool.id}, %{current_user: admin_user()})

      assert found["id"] == tool.id
      refute refetch(tool)
    end
  end

  describe "createWorkbenchJob" do
    test "it can create a job with read access" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"createWorkbenchJob" => job}}} = run_query("""
        mutation CreateWorkbenchJob($workbenchId: ID!, $attributes: WorkbenchJobAttributes!) {
          createWorkbenchJob(workbenchId: $workbenchId, attributes: $attributes) {
            id
            status
            prompt
            workbench { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"prompt" => "hello world"}}, %{current_user: admin_user()})

      assert job["workbench"]["id"] == workbench.id
      assert job["status"] == "PENDING"
      assert job["prompt"] == "hello world"
    end

    test "users without read access cannot create a job" do
      user = insert(:user)
      workbench = insert(:workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchJob($workbenchId: ID!) {
          createWorkbenchJob(workbenchId: $workbenchId, attributes: {prompt: "hello world"}) {
            id
            status
          }
        }
      """, %{"workbenchId" => workbench.id}, %{current_user: user})
    end

    test "it persists coding modes on job creation" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"createWorkbenchJob" => job}}} = run_query("""
        mutation CreateWorkbenchJob($workbenchId: ID!, $attributes: WorkbenchJobAttributes!) {
          createWorkbenchJob(workbenchId: $workbenchId, attributes: $attributes) {
            id
            modes {
              coding {
                approval
                babysit
                review
              }
            }
          }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{
          "prompt" => "fix the bug",
          "modes" => %{"coding" => %{"approval" => true, "review" => true}}
        }
      }, %{current_user: admin_user()})

      assert job["modes"]["coding"]["approval"] == true
      assert job["modes"]["coding"]["review"] == true

      db_job = Console.Repo.get!(Console.Schema.WorkbenchJob, job["id"])
      assert db_job.modes.coding.approval == true
      assert db_job.modes.coding.review == true
    end

    test "it persists file action modes, with updates capped by the workbench" do
      workbench = insert(:workbench, modes: %{filesystem: %{update: true, delete: true}})
      query = """
        mutation CreateWorkbenchJob($workbenchId: ID!, $attributes: WorkbenchJobAttributes!) {
          createWorkbenchJob(workbenchId: $workbenchId, attributes: $attributes) {
            modes { filesystem { update delete } }
          }
        }
      """

      {:ok, %{data: %{"createWorkbenchJob" => job}}} = run_query(query, %{
        "workbenchId" => workbench.id,
        "attributes" => %{"prompt" => "tidy up", "modes" => %{"filesystem" => %{"update" => false}}}
      }, %{current_user: admin_user()})
      assert job["modes"]["filesystem"] == %{"update" => false, "delete" => true}

      locked = insert(:workbench, modes: %{filesystem: %{update: false}})
      {:ok, %{data: %{"createWorkbenchJob" => job}}} = run_query(query, %{
        "workbenchId" => locked.id,
        "attributes" => %{"prompt" => "tidy up", "modes" => %{"filesystem" => %{"update" => true, "delete" => true}}}
      }, %{current_user: admin_user()})
      # deletes are the job's own choice
      assert job["modes"]["filesystem"] == %{"update" => false, "delete" => true}
    end
  end

  describe "createQueuedPrompt" do
    test "it can queue a prompt for a workbench job" do
      user = admin_user()
      job = insert(:workbench_job, user: user)
      dequeable_at = DateTime.utc_now() |> DateTime.add(60, :second) |> DateTime.truncate(:second)

      {:ok, %{data: %{"createQueuedPrompt" => prompt}}} = run_query("""
        mutation CreateQueuedPrompt($jobId: ID!, $attributes: QueuedPromptAttributes!) {
          createQueuedPrompt(jobId: $jobId, attributes: $attributes) {
            id
            prompt
            dequeableAt
            consumedAt
            user { id }
            workbenchJob { id }
          }
        }
      """, %{
        "jobId" => job.id,
        "attributes" => %{
          "prompt" => "from graphql later",
          "dequeableAt" => DateTime.to_iso8601(dequeable_at)
        }
      }, %{current_user: user})

      assert prompt["prompt"] == "from graphql later"
      {:ok, returned_dequeable_at, 0} = DateTime.from_iso8601(prompt["dequeableAt"])
      assert DateTime.compare(returned_dequeable_at, dequeable_at) == :eq
      refute prompt["consumedAt"]
      assert prompt["user"]["id"] == user.id
      assert prompt["workbenchJob"]["id"] == job.id
    end
  end

  describe "deleteQueuedPrompt" do
    test "it can delete a queued prompt" do
      user = admin_user()
      prompt = insert(:queued_prompt, user: user)

      {:ok, %{data: %{"deleteQueuedPrompt" => deleted}}} = run_query("""
        mutation DeleteQueuedPrompt($id: ID!) {
          deleteQueuedPrompt(id: $id) {
            id
          }
        }
      """, %{"id" => prompt.id}, %{current_user: user})

      assert deleted["id"] == prompt.id
      refute refetch(prompt)
    end
  end

  describe "createWorkbenchMessage" do
    test "it can create a user message on an idle job owned by the current user" do
      user = admin_user()
      workbench = insert(:workbench)
      job = insert(:workbench_job, user: user, workbench: workbench, status: :successful)

      {:ok, %{data: %{"createWorkbenchMessage" => activity}}} = run_query("""
        mutation CreateWorkbenchMessage($jobId: ID!, $attributes: WorkbenchMessageAttributes!) {
          createWorkbenchMessage(jobId: $jobId, attributes: $attributes) {
            id
            prompt
            type
            status
          }
        }
      """, %{"jobId" => job.id, "attributes" => %{"prompt" => "from graphql"}}, %{current_user: user})

      assert activity["prompt"] == "from graphql"
      assert activity["type"] == "USER"
      assert activity["status"] == "SUCCESSFUL"
    end
  end

  describe "workbenchPrFollowup" do
    test "it can create a user message on an idle pull request job" do
      user = admin_user()
      workbench = insert(:workbench)
      job = insert(:workbench_job, user: user, workbench: workbench, status: :successful)
      pr = insert(:pull_request, workbench_job: job)

      {:ok, %{data: %{"workbenchPrFollowup" => activity}}} = run_query("""
        mutation WorkbenchPrFollowup($url: String!, $attributes: WorkbenchMessageAttributes!) {
          workbenchPrFollowup(url: $url, attributes: $attributes) {
            id
            prompt
            type
            status
          }
        }
      """, %{"url" => pr.url, "attributes" => %{"prompt" => "from pr graphql"}}, %{current_user: user})

      assert activity["prompt"] == "from pr graphql"
      assert activity["type"] == "USER"
      assert activity["status"] == "SUCCESSFUL"
    end

    test "it returns an error when the pull request job is active" do
      user = admin_user()
      workbench = insert(:workbench)
      job = insert(:workbench_job, user: user, workbench: workbench, status: :running)
      pr = insert(:pull_request, workbench_job: job)

      {:ok, %{errors: [error | _]}} = run_query("""
        mutation WorkbenchPrFollowup($url: String!, $attributes: WorkbenchMessageAttributes!) {
          workbenchPrFollowup(url: $url, attributes: $attributes) {
            id
          }
        }
      """, %{"url" => pr.url, "attributes" => %{"prompt" => "while running"}}, %{current_user: user})

      assert error.message == "job is currently active, please wait for it to complete before prompting"
    end
  end

  describe "enqueueWorkbenchPrFollowup" do
    test "it can queue a prompt on a pull request job" do
      user = admin_user()
      workbench = insert(:workbench)
      job = insert(:workbench_job, user: user, workbench: workbench)
      pr = insert(:pull_request, workbench_job: job)
      dequeable_at = DateTime.utc_now() |> DateTime.add(60, :second) |> DateTime.truncate(:second)

      {:ok, %{data: %{"enqueueWorkbenchPrFollowup" => prompt}}} = run_query("""
        mutation EnqueueWorkbenchPrFollowup($url: String!, $attributes: QueuedPromptAttributes!) {
          enqueueWorkbenchPrFollowup(url: $url, attributes: $attributes) {
            id
            prompt
            dequeableAt
            workbenchJob { id }
            user { id }
          }
        }
      """, %{
        "url" => pr.url,
        "attributes" => %{
          "prompt" => "queued from pr graphql",
          "dequeableAt" => DateTime.to_iso8601(dequeable_at)
        }
      }, %{current_user: user})

      assert prompt["prompt"] == "queued from pr graphql"
      {:ok, returned_dequeable_at, 0} = DateTime.from_iso8601(prompt["dequeableAt"])
      assert DateTime.compare(returned_dequeable_at, dequeable_at) == :eq
      assert prompt["workbenchJob"]["id"] == job.id
      assert prompt["user"]["id"] == user.id
    end
  end

  describe "approveWorkbenchMcpApproval" do
    test "workbench writers can approve a pending MCP edit" do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{tool: "exec_k8s_pod"}, workbench, insert(:user))

      {:ok, %{data: %{"approveWorkbenchMcpApproval" => approved}}} = run_query("""
        mutation Approve($id: ID!) {
          approveWorkbenchMcpApproval(id: $id) { id status approver { id } }
        }
      """, %{"id" => approval.id}, %{current_user: user})

      assert approved["status"] == "APPROVED"
      assert approved["approver"]["id"] == user.id
    end

    test "readers cannot approve" do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{tool: "exec_k8s_pod"}, workbench, insert(:user))

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation Approve($id: ID!) {
          approveWorkbenchMcpApproval(id: $id) { id }
        }
      """, %{"id" => approval.id}, %{current_user: user})

      assert refetch(approval).status == :pending
    end
  end

  describe "denyWorkbenchMcpApproval" do
    test "workbench writers can deny a pending MCP edit" do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      {:ok, approval} = Console.AI.Workbench.MCP.Approvals.create(%{tool: "exec_k8s_pod"}, workbench, insert(:user))

      {:ok, %{data: %{"denyWorkbenchMcpApproval" => denied}}} = run_query("""
        mutation Deny($id: ID!) {
          denyWorkbenchMcpApproval(id: $id) { id status }
        }
      """, %{"id" => approval.id}, %{current_user: user})

      assert denied["status"] == "DENIED"
    end
  end

  describe "approveWorkbenchJobActivity" do
    test "it approves and invokes a function activity" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      job = insert(:workbench_job, workbench: workbench, status: :running)

      tool =
        insert(:workbench_tool,
          project: project,
          cloud_connection: insert(:cloud_connection),
          tool: :lambda,
          name: "lambda_tool_#{System.unique_integer([:positive])}",
          configuration: %{
            lambda: %{
              lambda_arn: "arn:aws:lambda:us-east-1:123456789012:function:plural-workbench-tool",
              description: "Invoke the Plural workbench Lambda function",
              input_schema: %{"type" => "object", "properties" => %{}, "required" => []}
            }
          }
        )

      input = %{"namespace" => "default", "deployment" => "api"}

      activity =
        insert(:workbench_job_activity,
          workbench_job: job,
          type: :function,
          status: :needs_approval,
          prompt: "approve the function",
          result: %{
            output: "waiting for user approval",
            function_call: %{
              name: tool.name,
              tool_id: tool.id,
              input: input
            }
          }
        )

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)

      expect(Stub, :invoke_lambda, fn :mock_conn, %InvokeLambdaInput{} = request, opts ->
        assert request.identifier == "arn:aws:lambda:us-east-1:123456789012:function:plural-workbench-tool"
        assert Jason.decode!(request.payload_json) == input
        assert opts == Client.lambda_rpc_opts()

        {:ok, %InvokeLambdaOutput{result: "complete"}}
      end)

      {:ok, %{data: %{"approveWorkbenchJobActivity" => updated}}} = run_query("""
        mutation ApproveWorkbenchJobActivity($id: ID!) {
          approveWorkbenchJobActivity(id: $id) {
            id
            status
            result { output }
          }
        }
      """, %{"id" => activity.id}, %{current_user: user})

      assert updated["id"] == activity.id
      assert updated["status"] == "SUCCESSFUL"
      assert {:ok, output} = Jason.decode(updated["result"]["output"])
      assert output["result"] == "complete"

      reloaded = refetch(activity)
      assert reloaded.status == :successful
    end
  end

  describe "rejectWorkbenchJobActivity" do
    test "it rejects an activity with a custom reason" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      job = insert(:workbench_job, workbench: workbench, status: :running)

      activity =
        insert(:workbench_job_activity,
          workbench_job: job,
          type: :function,
          status: :needs_approval,
          result: %{output: "waiting for user approval"}
        )

      {:ok, %{data: %{"rejectWorkbenchJobActivity" => updated}}} = run_query("""
        mutation RejectWorkbenchJobActivity($id: ID!, $reason: String) {
          rejectWorkbenchJobActivity(id: $id, reason: $reason) {
            id
            status
            result { output }
            user { name }
          }
        }
      """, %{"id" => activity.id, "reason" => "not approved"}, %{current_user: user})

      assert updated["id"] == activity.id
      assert updated["status"] == "REJECTED"
      assert updated["result"]["output"] == "not approved"
      assert updated["user"]["name"] == user.name

      reloaded = refetch(activity)
      assert reloaded.status == :rejected
      assert reloaded.user_id == user.id
      assert reloaded.result.output == "not approved"
    end
  end

  describe "updateWorkbenchJob" do
    test "job owner with workbench read access can set result topology" do
      user = admin_user()
      workbench = insert(:workbench)

      job =
        insert(:workbench_job,
          user: user,
          workbench: workbench,
          result:
            build(:workbench_job_result,
              working_theory: "theory",
              conclusion: "conclusion",
              topology: nil
            )
        )

      {:ok, %{data: %{"updateWorkbenchJob" => updated}}} = run_query("""
        mutation UpdateJobTopology($jobId: ID!, $attributes: WorkbenchJobUpdateAttributes!) {
          updateWorkbenchJob(jobId: $jobId, attributes: $attributes) {
            id
            result {
              topology
              workingTheory
              conclusion
            }
          }
        }
      """, %{
        "jobId" => job.id,
        "attributes" => %{"result" => %{"topology" => "graph LR; X-->Y"}}
      }, %{current_user: user})

      assert updated["id"] == job.id
      assert updated["result"]["topology"] == "graph LR; X-->Y"
      assert updated["result"]["workingTheory"] == "theory"
      assert updated["result"]["conclusion"] == "conclusion"
    end

    test "non-owner cannot update topology even with workbench access" do
      owner = insert(:user)
      other = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: other.id}])
      workbench = insert(:workbench, project: project)
      job = insert(:workbench_job, user: owner, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateJobTopology($jobId: ID!, $attributes: WorkbenchJobUpdateAttributes!) {
          updateWorkbenchJob(jobId: $jobId, attributes: $attributes) {
            id
          }
        }
      """, %{"jobId" => job.id, "attributes" => %{"result" => %{"topology" => "graph TD; A-->B"}}},
        %{current_user: other}
      )

      assert refetch(job.result).topology != "graph TD; A-->B"
    end
  end

  describe "cancelWorkbenchJob" do
    test "job owner can cancel the job" do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      job = insert(:workbench_job, user: user, workbench: workbench, status: :running)

      {:ok, %{data: %{"cancelWorkbenchJob" => updated}}} = run_query("""
        mutation CancelWorkbenchJob($jobId: ID!) {
          cancelWorkbenchJob(jobId: $jobId) {
            id
            status
          }
        }
      """, %{"jobId" => job.id}, %{current_user: user})

      assert updated["id"] == job.id
      assert updated["status"] == "CANCELLED"
      assert refetch(job).status == :cancelled
    end

    test "workbench writer can cancel another user's job" do
      owner = insert(:user)
      writer = insert(:user)

      workbench =
        insert(:workbench,
          read_bindings: [%{user_id: owner.id}],
          write_bindings: [%{user_id: writer.id}]
        )

      job = insert(:workbench_job, user: owner, workbench: workbench, status: :running)

      {:ok, %{data: %{"cancelWorkbenchJob" => updated}}} = run_query("""
        mutation CancelWorkbenchJob($jobId: ID!) {
          cancelWorkbenchJob(jobId: $jobId) {
            id
            status
          }
        }
      """, %{"jobId" => job.id}, %{current_user: writer})

      assert updated["status"] == "CANCELLED"
      assert refetch(job).status == :cancelled
    end

    test "reader who is not the owner cannot cancel" do
      owner = insert(:user)
      reader = insert(:user)

      workbench =
        insert(:workbench,
          read_bindings: [%{user_id: owner.id}, %{user_id: reader.id}]
        )

      job = insert(:workbench_job, user: owner, workbench: workbench, status: :running)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CancelWorkbenchJob($jobId: ID!) {
          cancelWorkbenchJob(jobId: $jobId) {
            id
            status
          }
        }
      """, %{"jobId" => job.id}, %{current_user: reader})

      assert refetch(job).status == :running
    end
  end

  describe "createWorkbenchCron" do
    test "it can create a workbench cron" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"createWorkbenchCron" => cron}}} = run_query("""
        mutation CreateWorkbenchCron($workbenchId: ID!, $attributes: WorkbenchCronAttributes!) {
          createWorkbenchCron(workbenchId: $workbenchId, attributes: $attributes) {
            id
            crontab
            prompt
            workbench { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"crontab" => "*/5 * * * *", "prompt" => "run analysis"}}, %{current_user: admin_user()})

      assert cron["workbench"]["id"] == workbench.id
      assert cron["crontab"] == "*/5 * * * *"
      assert cron["prompt"] == "run analysis"
    end

    test "project writers can create a cron" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)

      {:ok, %{data: %{"createWorkbenchCron" => cron}}} = run_query("""
        mutation CreateWorkbenchCron($workbenchId: ID!, $attributes: WorkbenchCronAttributes!) {
          createWorkbenchCron(workbenchId: $workbenchId, attributes: $attributes) {
            id
            crontab
            workbench { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"crontab" => "0 * * * *", "prompt" => "daily"}}, %{current_user: user})

      assert cron["workbench"]["id"] == workbench.id
      assert cron["crontab"] == "0 * * * *"
    end

    test "project readers cannot create a cron" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchCron($workbenchId: ID!, $attributes: WorkbenchCronAttributes!) {
          createWorkbenchCron(workbenchId: $workbenchId, attributes: $attributes) {
            id
            crontab
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"crontab" => "*/5 * * * *", "prompt" => "run"}}, %{current_user: user})
    end
  end

  describe "updateWorkbenchCron" do
    test "it can update a workbench cron" do
      workbench = insert(:workbench)
      admin = admin_user()

      cron =
        insert(:workbench_cron,
          workbench: workbench,
          user: admin,
          crontab: "0 * * * *",
          prompt: "old"
        )

      {:ok, %{data: %{"updateWorkbenchCron" => updated}}} = run_query("""
        mutation UpdateWorkbenchCron($id: ID!, $attributes: WorkbenchCronAttributes!) {
          updateWorkbenchCron(id: $id, attributes: $attributes) {
            id
            crontab
            prompt
          }
        }
      """, %{"id" => cron.id, "attributes" => %{"crontab" => "*/10 * * * *", "prompt" => "updated prompt"}}, %{current_user: admin})

      assert updated["id"] == cron.id
      assert updated["crontab"] == "*/10 * * * *"
      assert updated["prompt"] == "updated prompt"
    end

    test "it can set userId on a workbench cron" do
      admin = admin_user()
      actor = insert(:user)

      workbench =
        insert(:workbench,
          read_bindings: [%{user_id: actor.id}],
          write_bindings: [%{user_id: admin.id}]
        )

      cron =
        insert(:workbench_cron,
          workbench: workbench,
          user: admin,
          crontab: "0 * * * *",
          prompt: "old"
        )

      {:ok, %{data: %{"updateWorkbenchCron" => updated}}} = run_query("""
        mutation UpdateWorkbenchCron($id: ID!, $attributes: WorkbenchCronAttributes!) {
          updateWorkbenchCron(id: $id, attributes: $attributes) {
            id
            userId
          }
        }
      """, %{"id" => cron.id, "attributes" => %{"userId" => actor.id}}, %{current_user: admin})

      assert updated["id"] == cron.id
      assert updated["userId"] == actor.id
    end

    test "non-admin cannot update userId to another user on a workbench cron" do
      writer = insert(:user)
      other = insert(:user)

      workbench =
        insert(:workbench,
          write_bindings: [%{user_id: writer.id}],
          read_bindings: [%{user_id: other.id}]
        )

      cron =
        insert(:workbench_cron,
          workbench: workbench,
          user: writer,
          crontab: "0 * * * *",
          prompt: "old"
        )

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchCron($id: ID!, $attributes: WorkbenchCronAttributes!) {
          updateWorkbenchCron(id: $id, attributes: $attributes) {
            id
            userId
          }
        }
      """, %{"id" => cron.id, "attributes" => %{"userId" => other.id}}, %{current_user: writer})

      assert refetch(cron).user_id == writer.id
    end

    test "project readers cannot update a cron" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      cron = insert(:workbench_cron, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchCron($id: ID!, $attributes: WorkbenchCronAttributes!) {
          updateWorkbenchCron(id: $id, attributes: $attributes) {
            id
            crontab
          }
        }
      """, %{"id" => cron.id, "attributes" => %{"crontab" => "*/10 * * * *"}}, %{current_user: user})

      assert refetch(cron).crontab != "*/10 * * * *"
    end
  end

  describe "deleteWorkbenchCron" do
    test "it can delete a workbench cron" do
      workbench = insert(:workbench)
      cron = insert(:workbench_cron, workbench: workbench)

      {:ok, %{data: %{"deleteWorkbenchCron" => deleted}}} = run_query("""
        mutation DeleteWorkbenchCron($id: ID!) {
          deleteWorkbenchCron(id: $id) {
            id
          }
        }
      """, %{"id" => cron.id}, %{current_user: admin_user()})

      assert deleted["id"] == cron.id
      refute refetch(cron)
    end

    test "project readers cannot delete a cron" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      cron = insert(:workbench_cron, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchCron($id: ID!) {
          deleteWorkbenchCron(id: $id) {
            id
          }
        }
      """, %{"id" => cron.id}, %{current_user: user})

      assert refetch(cron)
    end
  end

  describe "workbenchCron" do
    test "it can fetch a workbench cron by id with read access" do
      workbench = insert(:workbench)
      cron = insert(:workbench_cron, workbench: workbench, crontab: "*/5 * * * *", prompt: "trigger-name")

      {:ok, %{data: %{"workbenchCron" => found}}} = run_query("""
        mutation GetWorkbenchCron($id: ID!) {
          workbenchCron(id: $id) {
            id
            crontab
            prompt
            workbench { id }
          }
        }
      """, %{"id" => cron.id}, %{current_user: admin_user()})

      assert found["id"] == cron.id
      assert found["crontab"] == "*/5 * * * *"
      assert found["prompt"] == "trigger-name"
      assert found["workbench"]["id"] == workbench.id
    end

    test "users without read access cannot fetch a workbench cron" do
      user = insert(:user)
      cron = insert(:workbench_cron)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation GetWorkbenchCron($id: ID!) {
          workbenchCron(id: $id) {
            id
          }
        }
      """, %{"id" => cron.id}, %{current_user: user})
    end
  end

  describe "createWorkbenchPrompt" do
    test "it can create a saved prompt with read access to the workbench" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"createWorkbenchPrompt" => prompt}}} = run_query("""
        mutation CreateWorkbenchPrompt($workbenchId: ID!, $attributes: WorkbenchPromptAttributes!) {
          createWorkbenchPrompt(workbenchId: $workbenchId, attributes: $attributes) {
            id
            prompt
            workbench { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{
        "prompt" => "saved hello",
        "title" => "Saved hello",
        "category" => "General"
      }}, %{current_user: admin_user()})

      assert prompt["workbench"]["id"] == workbench.id
      assert prompt["prompt"] == "saved hello"
    end

    test "project readers can create a prompt" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)

      {:ok, %{data: %{"createWorkbenchPrompt" => prompt}}} = run_query("""
        mutation CreateWorkbenchPrompt($workbenchId: ID!, $attributes: WorkbenchPromptAttributes!) {
          createWorkbenchPrompt(workbenchId: $workbenchId, attributes: $attributes) {
            id
            prompt
            workbench { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{
        "prompt" => "from reader",
        "title" => "From reader",
        "category" => "General"
      }}, %{current_user: user})

      assert prompt["workbench"]["id"] == workbench.id
      assert prompt["prompt"] == "from reader"
    end

    test "users without read access cannot create a prompt" do
      user = insert(:user)
      workbench = insert(:workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchPrompt($workbenchId: ID!, $attributes: WorkbenchPromptAttributes!) {
          createWorkbenchPrompt(workbenchId: $workbenchId, attributes: $attributes) {
            id
            prompt
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{
        "prompt" => "nope",
        "title" => "Nope",
        "category" => "General"
      }}, %{current_user: user})
    end
  end

  describe "updateWorkbenchPrompt" do
    test "it can update a saved prompt" do
      workbench = insert(:workbench)
      p = insert(:workbench_prompt, workbench: workbench, prompt: "old")

      {:ok, %{data: %{"updateWorkbenchPrompt" => updated}}} = run_query("""
        mutation UpdateWorkbenchPrompt($id: ID!, $attributes: WorkbenchPromptAttributes!) {
          updateWorkbenchPrompt(id: $id, attributes: $attributes) {
            id
            prompt
          }
        }
      """, %{"id" => p.id, "attributes" => %{"prompt" => "new content"}}, %{current_user: admin_user()})

      assert updated["id"] == p.id
      assert updated["prompt"] == "new content"
    end

    test "users without access cannot update a prompt" do
      user = insert(:user)
      p = insert(:workbench_prompt, prompt: "unchanged")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchPrompt($id: ID!, $attributes: WorkbenchPromptAttributes!) {
          updateWorkbenchPrompt(id: $id, attributes: $attributes) {
            id
            prompt
          }
        }
      """, %{"id" => p.id, "attributes" => %{"prompt" => "hacked"}}, %{current_user: user})

      assert refetch(p).prompt == "unchanged"
    end
  end

  describe "deleteWorkbenchPrompt" do
    test "it can delete a saved prompt" do
      workbench = insert(:workbench)
      p = insert(:workbench_prompt, workbench: workbench)

      {:ok, %{data: %{"deleteWorkbenchPrompt" => deleted}}} = run_query("""
        mutation DeleteWorkbenchPrompt($id: ID!) {
          deleteWorkbenchPrompt(id: $id) {
            id
          }
        }
      """, %{"id" => p.id}, %{current_user: admin_user()})

      assert deleted["id"] == p.id
      refute refetch(p)
    end

    test "users without access cannot delete a prompt" do
      user = insert(:user)
      p = insert(:workbench_prompt)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchPrompt($id: ID!) {
          deleteWorkbenchPrompt(id: $id) {
            id
          }
        }
      """, %{"id" => p.id}, %{current_user: user})

      assert refetch(p)
    end
  end

  describe "createWorkbenchSkill" do
    test "it can create a saved skill with write access to the workbench" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"createWorkbenchSkill" => skill}}} = run_query("""
        mutation CreateWorkbenchSkill($workbenchId: ID!, $attributes: WorkbenchSkillAttributes!) {
          createWorkbenchSkill(workbenchId: $workbenchId, attributes: $attributes) {
            id
            name
            description
            contents
            workbench { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"name" => "my-skill", "description" => "desc", "contents" => "echo hello"}}, %{current_user: admin_user()})

      assert skill["workbench"]["id"] == workbench.id
      assert skill["name"] == "my-skill"
      assert skill["description"] == "desc"
      assert skill["contents"] == "echo hello"
    end

    test "project readers cannot create a skill" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchSkill($workbenchId: ID!, $attributes: WorkbenchSkillAttributes!) {
          createWorkbenchSkill(workbenchId: $workbenchId, attributes: $attributes) {
            id
            name
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"name" => "forbidden", "contents" => "nope"}}, %{current_user: user})
    end
  end

  describe "updateWorkbenchSkill" do
    test "it can update a saved skill" do
      workbench = insert(:workbench)
      skill = insert(:workbench_skill, workbench: workbench, name: "old", description: "old", contents: "before")

      {:ok, %{data: %{"updateWorkbenchSkill" => updated}}} = run_query("""
        mutation UpdateWorkbenchSkill($id: ID!, $attributes: WorkbenchSkillAttributes!) {
          updateWorkbenchSkill(id: $id, attributes: $attributes) {
            id
            name
            description
            contents
          }
        }
      """, %{"id" => skill.id, "attributes" => %{"name" => "new", "description" => "new-desc", "contents" => "after"}}, %{current_user: admin_user()})

      assert updated["id"] == skill.id
      assert updated["name"] == "new"
      assert updated["description"] == "new-desc"
      assert updated["contents"] == "after"
    end

    test "project readers cannot update a skill" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      skill = insert(:workbench_skill, workbench: workbench, name: "secret", contents: "secret")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchSkill($id: ID!, $attributes: WorkbenchSkillAttributes!) {
          updateWorkbenchSkill(id: $id, attributes: $attributes) {
            id
            name
          }
        }
      """, %{"id" => skill.id, "attributes" => %{"name" => "hacked", "contents" => "hacked"}}, %{current_user: user})

      assert refetch(skill).name == "secret"
    end
  end

  describe "deleteWorkbenchSkill" do
    test "it can delete a saved skill" do
      workbench = insert(:workbench)
      skill = insert(:workbench_skill, workbench: workbench)

      {:ok, %{data: %{"deleteWorkbenchSkill" => deleted}}} = run_query("""
        mutation DeleteWorkbenchSkill($id: ID!) {
          deleteWorkbenchSkill(id: $id) {
            id
          }
        }
      """, %{"id" => skill.id}, %{current_user: admin_user()})

      assert deleted["id"] == skill.id
      refute refetch(skill)
    end

    test "project readers cannot delete a skill" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      skill = insert(:workbench_skill, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchSkill($id: ID!) {
          deleteWorkbenchSkill(id: $id) {
            id
          }
        }
      """, %{"id" => skill.id}, %{current_user: user})

      assert refetch(skill)
    end
  end

  describe "updateWorkbenchKnowledge" do
    test "it can update saved knowledge" do
      workbench = insert(:workbench)
      knowledge = insert(:workbench_knowledge, workbench: workbench, name: "old", description: "old", knowledge: "before")

      {:ok, %{data: %{"updateWorkbenchKnowledge" => updated}}} = run_query("""
        mutation UpdateWorkbenchKnowledge($id: ID!, $attributes: WorkbenchKnowledgeAttributes!) {
          updateWorkbenchKnowledge(id: $id, attributes: $attributes) {
            id
            name
            description
            knowledge
            labels
          }
        }
      """, %{"id" => knowledge.id, "attributes" => %{"name" => "new", "description" => "new-desc", "knowledge" => "after", "labels" => ["updated"]}}, %{current_user: admin_user()})

      assert updated["id"] == knowledge.id
      assert updated["name"] == "new"
      assert updated["description"] == "new-desc"
      assert updated["knowledge"] == "after"
      assert updated["labels"] == ["updated"]
    end

    test "project readers cannot update knowledge" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      knowledge = insert(:workbench_knowledge, workbench: workbench, name: "secret", knowledge: "secret")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchKnowledge($id: ID!, $attributes: WorkbenchKnowledgeAttributes!) {
          updateWorkbenchKnowledge(id: $id, attributes: $attributes) {
            id
            name
          }
        }
      """, %{"id" => knowledge.id, "attributes" => %{"name" => "hacked", "knowledge" => "hacked"}}, %{current_user: user})

      assert refetch(knowledge).name == "secret"
    end
  end

  describe "deleteWorkbenchKnowledge" do
    test "it can delete saved knowledge" do
      workbench = insert(:workbench)
      knowledge = insert(:workbench_knowledge, workbench: workbench)

      {:ok, %{data: %{"deleteWorkbenchKnowledge" => deleted}}} = run_query("""
        mutation DeleteWorkbenchKnowledge($id: ID!) {
          deleteWorkbenchKnowledge(id: $id) {
            id
          }
        }
      """, %{"id" => knowledge.id}, %{current_user: admin_user()})

      assert deleted["id"] == knowledge.id
      refute refetch(knowledge)
    end

    test "project readers cannot delete knowledge" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      knowledge = insert(:workbench_knowledge, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchKnowledge($id: ID!) {
          deleteWorkbenchKnowledge(id: $id) {
            id
          }
        }
      """, %{"id" => knowledge.id}, %{current_user: user})

      assert refetch(knowledge)
    end
  end

  describe "createWorkbenchEval" do
    test "it can create an eval with write access to the workbench" do
      workbench = insert(:workbench)

      {:ok, %{data: %{"createWorkbenchEval" => eval}}} = run_query("""
        mutation CreateWorkbenchEval($workbenchId: ID!, $attributes: WorkbenchEvalAttributes!) {
          createWorkbenchEval(workbenchId: $workbenchId, attributes: $attributes) {
            id
            conclusionRules
            promptRules
            progressRules
            automation {
              enabled
              maxScore
              maxSkills
              instructions
            }
            workbench { id }
          }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{
          "conclusionRules" => "c1",
          "promptRules" => "p1",
          "progressRules" => "g1",
          "automation" => %{
            "enabled" => true,
            "maxScore" => 8,
            "maxSkills" => 12,
            "instructions" => "Prioritize runbooks."
          }
        }
      }, %{current_user: admin_user()})

      assert eval["workbench"]["id"] == workbench.id
      assert eval["conclusionRules"] == "c1"
      assert eval["promptRules"] == "p1"
      assert eval["progressRules"] == "g1"
      assert eval["automation"] == %{
               "enabled" => true,
               "maxScore" => 8,
               "maxSkills" => 12,
               "instructions" => "Prioritize runbooks."
             }
    end

    test "requires a max score when automation is enabled" do
      workbench = insert(:workbench)

      {:ok, %{errors: [_ | _]}} =
        run_query("""
          mutation CreateWorkbenchEval($workbenchId: ID!, $attributes: WorkbenchEvalAttributes!) {
            createWorkbenchEval(workbenchId: $workbenchId, attributes: $attributes) {
              id
            }
          }
        """, %{
          "workbenchId" => workbench.id,
          "attributes" => %{"automation" => %{"enabled" => true}}
        }, %{current_user: admin_user()})
    end

    test "project readers cannot create an eval" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchEval($workbenchId: ID!, $attributes: WorkbenchEvalAttributes!) {
          createWorkbenchEval(workbenchId: $workbenchId, attributes: $attributes) {
            id
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"conclusionRules" => "x"}}, %{current_user: user})
    end
  end

  describe "updateWorkbenchEval" do
    test "it can update an eval" do
      workbench = insert(:workbench)
      eval = insert(:workbench_eval, workbench: workbench, conclusion_rules: "old")

      {:ok, %{data: %{"updateWorkbenchEval" => updated}}} = run_query("""
        mutation UpdateWorkbenchEval($id: ID!, $attributes: WorkbenchEvalAttributes!) {
          updateWorkbenchEval(id: $id, attributes: $attributes) {
            id
            conclusionRules
            promptRules
          }
        }
      """, %{
        "id" => eval.id,
        "attributes" => %{"conclusionRules" => "new", "promptRules" => "np"}
      }, %{current_user: admin_user()})

      assert updated["id"] == eval.id
      assert updated["conclusionRules"] == "new"
      assert updated["promptRules"] == "np"
    end

    test "project readers cannot update an eval" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      eval = insert(:workbench_eval, workbench: workbench, conclusion_rules: "secret")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchEval($id: ID!, $attributes: WorkbenchEvalAttributes!) {
          updateWorkbenchEval(id: $id, attributes: $attributes) {
            id
          }
        }
      """, %{"id" => eval.id, "attributes" => %{"conclusionRules" => "hacked"}}, %{current_user: user})

      assert refetch(eval).conclusion_rules == "secret"
    end
  end

  describe "deleteWorkbenchEval" do
    test "it can delete an eval" do
      workbench = insert(:workbench)
      eval = insert(:workbench_eval, workbench: workbench)

      {:ok, %{data: %{"deleteWorkbenchEval" => deleted}}} = run_query("""
        mutation DeleteWorkbenchEval($id: ID!) {
          deleteWorkbenchEval(id: $id) {
            id
          }
        }
      """, %{"id" => eval.id}, %{current_user: admin_user()})

      assert deleted["id"] == eval.id
      refute refetch(eval)
    end

    test "project readers cannot delete an eval" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      eval = insert(:workbench_eval, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchEval($id: ID!) {
          deleteWorkbenchEval(id: $id) {
            id
          }
        }
      """, %{"id" => eval.id}, %{current_user: user})

      assert refetch(eval)
    end
  end

  describe "createWorkbenchWebhook" do
    test "it can create a workbench webhook with observability webhook" do
      user = admin_user()
      workbench = insert(:workbench)
      obs_webhook = insert(:observability_webhook, read_bindings: [%{user_id: user.id}])

      {:ok, %{data: %{"createWorkbenchWebhook" => webhook}}} = run_query("""
        mutation CreateWorkbenchWebhook($workbenchId: ID!, $attributes: WorkbenchWebhookAttributes!) {
          createWorkbenchWebhook(workbenchId: $workbenchId, attributes: $attributes) {
            id
            name
            workbench { id }
            webhook { id }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"name" => "my-webhook", "webhookId" => obs_webhook.id}}, %{current_user: user})

      assert webhook["workbench"]["id"] == workbench.id
      assert webhook["name"] == "my-webhook"
      assert webhook["webhook"]["id"] == obs_webhook.id
    end

    test "it can create a workbench webhook with issue webhook and query association" do
      user = admin_user()
      workbench = insert(:workbench)
      issue_wh = insert(:issue_webhook, read_bindings: [%{user_id: user.id}])

      {:ok, %{data: %{"createWorkbenchWebhook" => webhook}}} = run_query("""
        mutation CreateWorkbenchWebhook($workbenchId: ID!, $attributes: WorkbenchWebhookAttributes!) {
          createWorkbenchWebhook(workbenchId: $workbenchId, attributes: $attributes) {
            id
            name
            workbench { id }
            issueWebhook { id name }
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"name" => "issue-trigger", "issueWebhookId" => issue_wh.id}}, %{current_user: user})

      assert webhook["workbench"]["id"] == workbench.id
      assert webhook["name"] == "issue-trigger"
      assert webhook["issueWebhook"]["id"] == issue_wh.id
      assert webhook["issueWebhook"]["name"] == issue_wh.name
    end

    test "project readers cannot create a webhook" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      obs_webhook = insert(:observability_webhook)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchWebhook($workbenchId: ID!, $attributes: WorkbenchWebhookAttributes!) {
          createWorkbenchWebhook(workbenchId: $workbenchId, attributes: $attributes) {
            id
            name
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"name" => "forbidden", "webhookId" => obs_webhook.id}}, %{current_user: user})
    end

    test "project writers cannot create a webhook for an inaccessible observability webhook" do
      user = insert(:user)
      other = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      obs_webhook = insert(:observability_webhook, read_bindings: [%{user_id: other.id}])

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchWebhook($workbenchId: ID!, $attributes: WorkbenchWebhookAttributes!) {
          createWorkbenchWebhook(workbenchId: $workbenchId, attributes: $attributes) {
            id
          }
        }
      """, %{"workbenchId" => workbench.id, "attributes" => %{"name" => "forbidden-by-webhook", "webhookId" => obs_webhook.id}}, %{current_user: user})
    end
  end

  describe "updateWorkbenchWebhook" do
    test "it can update a workbench webhook" do
      user = insert(:user)
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])
      webhook = insert(:observability_webhook, read_bindings: [%{user_id: user.id}])
      webhook = insert(:workbench_webhook, workbench: workbench, webhook: webhook, name: "original", user: admin_user())

      {:ok, %{data: %{"updateWorkbenchWebhook" => updated}}} = run_query("""
        mutation UpdateWorkbenchWebhook($id: ID!, $attributes: WorkbenchWebhookAttributes!) {
          updateWorkbenchWebhook(id: $id, attributes: $attributes) {
            id
            name
            matches { substring caseInsensitive }
          }
        }
      """, %{"id" => webhook.id, "attributes" => %{"name" => "updated-name", "matches" => %{"substring" => "error", "caseInsensitive" => true}}}, %{current_user: admin_user()})

      assert updated["id"] == webhook.id
      assert updated["name"] == "updated-name"
      assert updated["matches"]["substring"] == "error"
      assert updated["matches"]["caseInsensitive"] == true
    end

    test "it can set userId on a workbench webhook" do
      admin = admin_user()
      actor = insert(:user)

      workbench =
        insert(:workbench,
          read_bindings: [%{user_id: actor.id}],
          write_bindings: [%{user_id: admin.id}]
        )

      obs = insert(:observability_webhook, read_bindings: [%{user_id: admin.id}])

      webhook =
        insert(:workbench_webhook,
          workbench: workbench,
          webhook: obs,
          user: admin,
          name: "gql-user-id"
        )

      {:ok, %{data: %{"updateWorkbenchWebhook" => updated}}} = run_query("""
        mutation UpdateWorkbenchWebhook($id: ID!, $attributes: WorkbenchWebhookAttributes!) {
          updateWorkbenchWebhook(id: $id, attributes: $attributes) {
            id
            userId
          }
        }
      """, %{"id" => webhook.id, "attributes" => %{"userId" => actor.id}}, %{current_user: admin})

      assert updated["id"] == webhook.id
      assert updated["userId"] == actor.id
    end

    test "non-admin cannot update userId to another user on a workbench webhook" do
      writer = insert(:user)
      other = insert(:user)

      workbench =
        insert(:workbench,
          write_bindings: [%{user_id: writer.id}],
          read_bindings: [%{user_id: other.id}]
        )

      obs = insert(:observability_webhook, read_bindings: [%{user_id: writer.id}])

      webhook =
        insert(:workbench_webhook,
          workbench: workbench,
          webhook: obs,
          user: writer,
          name: "gql-user-restrict"
        )

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchWebhook($id: ID!, $attributes: WorkbenchWebhookAttributes!) {
          updateWorkbenchWebhook(id: $id, attributes: $attributes) {
            id
            userId
          }
        }
      """, %{"id" => webhook.id, "attributes" => %{"userId" => other.id}}, %{current_user: writer})

      assert refetch(webhook).user_id == writer.id
    end

    test "project readers cannot update a webhook" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      webhook = insert(:workbench_webhook, workbench: workbench, name: "original")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchWebhook($id: ID!, $attributes: WorkbenchWebhookAttributes!) {
          updateWorkbenchWebhook(id: $id, attributes: $attributes) {
            id
            name
          }
        }
      """, %{"id" => webhook.id, "attributes" => %{"name" => "updated"}}, %{current_user: user})

      assert refetch(webhook).name == "original"
    end

    test "project writers cannot update a webhook to an inaccessible issue webhook" do
      user = insert(:user)
      other = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      allowed_obs_webhook = insert(:observability_webhook, read_bindings: [%{user_id: user.id}])
      denied_issue_webhook = insert(:issue_webhook, read_bindings: [%{user_id: other.id}])
      webhook = insert(:workbench_webhook, workbench: workbench, webhook: allowed_obs_webhook, name: "original", user: user)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchWebhook($id: ID!, $attributes: WorkbenchWebhookAttributes!) {
          updateWorkbenchWebhook(id: $id, attributes: $attributes) {
            id
          }
        }
      """, %{"id" => webhook.id, "attributes" => %{"issueWebhookId" => denied_issue_webhook.id}}, %{current_user: user})

      assert refetch(webhook).issue_webhook_id == nil
    end
  end

  describe "getWorkbenchWebhook" do
    test "it can fetch a workbench webhook by id with read access" do
      workbench = insert(:workbench)
      webhook = insert(:workbench_webhook, workbench: workbench, name: "trigger-name")

      {:ok, %{data: %{"getWorkbenchWebhook" => found}}} = run_query("""
        mutation GetWorkbenchWebhook($id: ID!) {
          getWorkbenchWebhook(id: $id) {
            id
            name
            workbench { id }
          }
        }
      """, %{"id" => webhook.id}, %{current_user: admin_user()})

      assert found["id"] == webhook.id
      assert found["name"] == "trigger-name"
      assert found["workbench"]["id"] == workbench.id
    end

    test "users without read access cannot fetch a workbench webhook" do
      user = insert(:user)
      webhook = insert(:workbench_webhook)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation GetWorkbenchWebhook($id: ID!) {
          getWorkbenchWebhook(id: $id) {
            id
          }
        }
      """, %{"id" => webhook.id}, %{current_user: user})
    end
  end

  describe "deleteWorkbenchWebhook" do
    test "it can delete a workbench webhook" do
      workbench = insert(:workbench)
      webhook = insert(:workbench_webhook, workbench: workbench)

      {:ok, %{data: %{"deleteWorkbenchWebhook" => deleted}}} = run_query("""
        mutation DeleteWorkbenchWebhook($id: ID!) {
          deleteWorkbenchWebhook(id: $id) {
            id
          }
        }
      """, %{"id" => webhook.id}, %{current_user: admin_user()})

      assert deleted["id"] == webhook.id
      refute refetch(webhook)
    end

    test "project readers cannot delete a webhook" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      webhook = insert(:workbench_webhook, workbench: workbench)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchWebhook($id: ID!) {
          deleteWorkbenchWebhook(id: $id) {
            id
          }
        }
      """, %{"id" => webhook.id}, %{current_user: user})

      assert refetch(webhook)
    end
  end

  describe "createWorkbenchChatbot" do
    test "it can create a workbench chatbot" do
      user = admin_user()
      workbench = insert(:workbench)
      conn = insert(:chat_connection, read_bindings: [%{user_id: user.id}])
      channel = "C-gql-create-#{System.unique_integer([:positive])}"

      {:ok, %{data: %{"createWorkbenchChatbot" => bot}}} = run_query("""
        mutation CreateWorkbenchChatbot($workbenchId: ID!, $attributes: WorkbenchChatbotAttributes!) {
          createWorkbenchChatbot(workbenchId: $workbenchId, attributes: $attributes) {
            id
            channel
            workbench { id }
            chatConnection { id name }
          }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{"chatConnectionId" => conn.id, "channel" => channel}
      }, %{current_user: user})

      assert bot["workbench"]["id"] == workbench.id
      assert bot["channel"] == channel
      assert bot["chatConnection"]["id"] == conn.id
    end

    test "project readers cannot create a chatbot" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      conn = insert(:chat_connection)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchChatbot($workbenchId: ID!, $attributes: WorkbenchChatbotAttributes!) {
          createWorkbenchChatbot(workbenchId: $workbenchId, attributes: $attributes) {
            id
          }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{
          "chatConnectionId" => conn.id,
          "channel" => "C-forbidden-#{System.unique_integer([:positive])}"
        }
      }, %{current_user: user})
    end

    test "project writers cannot create a chatbot for an inaccessible chat connection" do
      user = insert(:user)
      other = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      conn = insert(:chat_connection, read_bindings: [%{user_id: other.id}])

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchChatbot($workbenchId: ID!, $attributes: WorkbenchChatbotAttributes!) {
          createWorkbenchChatbot(workbenchId: $workbenchId, attributes: $attributes) {
            id
          }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{
          "chatConnectionId" => conn.id,
          "channel" => "C-inaccessible-#{System.unique_integer([:positive])}"
        }
      }, %{current_user: user})
    end
  end

  describe "updateWorkbenchChatbot" do
    test "it can update a workbench chatbot" do
      user = admin_user()
      workbench = insert(:workbench)
      conn = insert(:chat_connection, read_bindings: [%{user_id: user.id}])
      channel_new = "C-gql-updated-#{System.unique_integer([:positive])}"

      bot =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          user: user,
          channel: "C-gql-original-#{System.unique_integer([:positive])}"
        )

      {:ok, %{data: %{"updateWorkbenchChatbot" => updated}}} = run_query("""
        mutation UpdateWorkbenchChatbot($id: ID!, $attributes: WorkbenchChatbotAttributes!) {
          updateWorkbenchChatbot(id: $id, attributes: $attributes) {
            id
            channel
          }
        }
      """, %{"id" => bot.id, "attributes" => %{"channel" => channel_new}}, %{current_user: user})

      assert updated["id"] == bot.id
      assert updated["channel"] == channel_new
    end

    test "it can set userId on a workbench chatbot" do
      admin = admin_user()
      actor = insert(:user)

      workbench =
        insert(:workbench,
          read_bindings: [%{user_id: actor.id}],
          write_bindings: [%{user_id: admin.id}]
        )

      conn = insert(:chat_connection, read_bindings: [%{user_id: admin.id}])

      bot =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          user: admin,
          channel: "C-gql-user-#{System.unique_integer([:positive])}"
        )

      {:ok, %{data: %{"updateWorkbenchChatbot" => updated}}} = run_query("""
        mutation UpdateWorkbenchChatbot($id: ID!, $attributes: WorkbenchChatbotAttributes!) {
          updateWorkbenchChatbot(id: $id, attributes: $attributes) {
            id
            userId
          }
        }
      """, %{"id" => bot.id, "attributes" => %{"userId" => actor.id}}, %{current_user: admin})

      assert updated["id"] == bot.id
      assert updated["userId"] == actor.id
    end

    test "project readers cannot update a chatbot" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      conn = insert(:chat_connection)

      bot =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          channel: "C-gql-readonly-#{System.unique_integer([:positive])}"
        )

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation UpdateWorkbenchChatbot($id: ID!, $attributes: WorkbenchChatbotAttributes!) {
          updateWorkbenchChatbot(id: $id, attributes: $attributes) {
            id
            channel
          }
        }
      """, %{"id" => bot.id, "attributes" => %{"channel" => "C-never"}}, %{current_user: user})

      assert refetch(bot).channel != "C-never"
    end
  end

  describe "deleteWorkbenchChatbot" do
    test "it can delete a workbench chatbot" do
      workbench = insert(:workbench)
      conn = insert(:chat_connection)

      bot =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          channel: "C-gql-delete-#{System.unique_integer([:positive])}"
        )

      {:ok, %{data: %{"deleteWorkbenchChatbot" => deleted}}} = run_query("""
        mutation DeleteWorkbenchChatbot($id: ID!) {
          deleteWorkbenchChatbot(id: $id) {
            id
          }
        }
      """, %{"id" => bot.id}, %{current_user: admin_user()})

      assert deleted["id"] == bot.id
      refute refetch(bot)
    end

    test "project readers cannot delete a chatbot" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      conn = insert(:chat_connection)

      bot =
        insert(:workbench_chatbot,
          workbench: workbench,
          chat_connection: conn,
          channel: "C-gql-nodelete-#{System.unique_integer([:positive])}"
        )

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation DeleteWorkbenchChatbot($id: ID!) {
          deleteWorkbenchChatbot(id: $id) {
            id
          }
        }
      """, %{"id" => bot.id}, %{current_user: user})

      assert refetch(bot)
    end
  end

  describe "workbench policy CRUD" do
    test "workbench writers can create, update, and delete policy associations" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      policy = insert(:policy, project: project)

      {:ok, %{data: %{"createWorkbenchPolicy" => association}}} = run_query("""
        mutation CreateWorkbenchPolicy($workbenchId: ID!, $attributes: WorkbenchPolicyAttributes!) {
          createWorkbenchPolicy(workbenchId: $workbenchId, attributes: $attributes) {
            id
            policy { id name }
            matches { regexes }
          }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{
          "policyId" => policy.id,
          "matches" => %{"regexes" => ["^kubernetes\\."]}
        }
      }, %{current_user: user})

      assert association["policy"]["id"] == policy.id
      assert association["matches"]["regexes"] == ["^kubernetes\\."]

      {:ok, %{data: %{"updateWorkbenchPolicy" => updated}}} = run_query("""
        mutation UpdateWorkbenchPolicy($id: ID!, $attributes: WorkbenchPolicyUpdateAttributes!) {
          updateWorkbenchPolicy(id: $id, attributes: $attributes) {
            id
            matches { regexes }
          }
        }
      """, %{
        "id" => association["id"],
        "attributes" => %{"matches" => %{"regexes" => ["^terraform\\."]}}
      }, %{current_user: user})

      assert updated["matches"]["regexes"] == ["^terraform\\."]

      {:ok, %{data: %{"deleteWorkbenchPolicy" => deleted}}} = run_query("""
        mutation DeleteWorkbenchPolicy($id: ID!) {
          deleteWorkbenchPolicy(id: $id) { id }
        }
      """, %{"id" => association["id"]}, %{current_user: user})

      assert deleted["id"] == association["id"]
    end

    test "workbench readers cannot create policy associations" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: project)
      policy = insert(:policy, project: project)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation CreateWorkbenchPolicy($workbenchId: ID!, $attributes: WorkbenchPolicyAttributes!) {
          createWorkbenchPolicy(workbenchId: $workbenchId, attributes: $attributes) { id }
        }
      """, %{
        "workbenchId" => workbench.id,
        "attributes" => %{
          "policyId" => policy.id,
          "matches" => %{"regexes" => [".*"]}
        }
      }, %{current_user: user})
    end
  end
end
