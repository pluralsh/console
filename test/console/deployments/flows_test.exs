defmodule Console.Deployments.FlowsTest do
  use Console.DataCase, async: true
  alias Console.Deployments.Flows
  alias Console.PubSub

  describe "upsert_flow/2" do
    test "admins can create a flow" do
      admin = admin_user()

      {:ok, flow} = Flows.upsert_flow(%{name: "test"}, admin)

      assert flow.name == "test"

      assert_receive {:event, %PubSub.FlowCreated{item: ^flow}}
    end

    test "it can update an existing flow" do
      admin = admin_user()
      flow = insert(:flow)

      {:ok, upd} = Flows.upsert_flow(%{name: flow.name, description: "test description"}, admin)

      assert upd.id == flow.id
      assert upd.name == flow.name
      assert upd.description == "test description"

      assert_receive {:event, %PubSub.FlowUpdated{item: ^upd}}
    end

    test "project writers can upsert a flow" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, flow} = Flows.upsert_flow(%{name: "test", project_id: project.id}, user)

      assert flow.name == "test"
    end

    test "writers can upsert server associations" do
      user = insert(:user)
      other = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}, %{user_id: other.id}])
      flow = insert(:flow, name: "test", project: project)
      server = insert(:mcp_server,  write_bindings: [%{user_id: user.id}])

      {:ok, f} = Flows.upsert_flow(%{
        name: "test",
        server_associations: [%{server_id: server.id}]
      }, user)

      assert f.id == flow.id
      assert f.name == "test"

      {:error, _} = Flows.upsert_flow(%{
        name: "test",
        server_associations: [%{server_id: server.id}]
      }, other)
    end

    test "writers can only link workbenches they can read" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      insert(:flow, name: "test", project: project)
      hidden = insert(:workbench)
      readable = insert(:workbench, read_bindings: [%{user_id: user.id}])

      {:error, _} = Flows.upsert_flow(%{name: "test", flow_workbenches: [%{workbench_id: hidden.id}]}, user)
      {:ok, flow} = Flows.upsert_flow(%{name: "test", flow_workbenches: [%{workbench_id: readable.id}]}, user)
      assert [%{workbench_id: id}] = Console.Repo.preload(flow, :flow_workbenches, force: true).flow_workbenches
      assert id == readable.id

      {:error, _} = Flows.upsert_flow(%{name: "other", project_id: project.id, flow_workbenches: [%{workbench_id: hidden.id}]}, user)
    end

    test "a workbench linked by someone else doesn't block a writer's other edits" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      flow = insert(:flow, name: "test", project: project)
      hidden = insert(:workbench)
      insert(:flow_workbench, flow: flow, workbench: hidden)

      {:ok, _} = Flows.upsert_flow(%{name: "test", description: "edited", flow_workbenches: [%{workbench_id: hidden.id}]}, user)
    end

    test "non-admins cannot upsert a flow" do
      {:error, _} = Flows.upsert_flow(%{name: "test"}, insert(:user))
    end
  end

  describe "accessible_by_name/2" do
    test "reader can fetch flow by name" do
      user = insert(:user)
      flow = insert(:flow, name: "my-flow", read_bindings: [%{user_id: user.id}])

      {:ok, found} = Flows.accessible_by_name(flow.name, user)

      assert found.id == flow.id
      assert found.name == flow.name
    end

    test "non-reader cannot fetch flow by name" do
      user = insert(:user)
      flow = insert(:flow, name: "other-flow")

      {:error, _} = Flows.accessible_by_name(flow.name, user)
    end

    test "raises when flow name does not exist" do
      user = insert(:user)

      assert_raise Ecto.NoResultsError, fn ->
        Flows.accessible_by_name("nonexistent-flow", user)
      end
    end
  end

  describe "delete_flow/2" do
    test "writers can delete a flow" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])

      {:ok, del} = Flows.delete_flow(flow.id, user)

      assert del.id == flow.id

      refute refetch(flow)

      assert_receive {:event, %PubSub.FlowDeleted{item: ^del}}
    end

    test "non writers cannot delete" do
      user = insert(:user)
      flow = insert(:flow)

      {:error, _} = Flows.delete_flow(flow.id, user)
    end
  end

  describe "upsert_mcp_server/2" do
    test "admins can create a mcp_server" do
      admin = admin_user()

      {:ok, mcp_server} = Flows.upsert_mcp_server(%{
        name: "test",
        url: "https://example.com"
      }, admin)

      assert mcp_server.name == "test"
    end

    test "it can update an existing mcp_server" do
      admin = admin_user()
      mcp_server = insert(:mcp_server)

      {:ok, upd} = Flows.upsert_mcp_server(%{
        name: mcp_server.name,
        url: "https://example.com"
      }, admin)

      assert upd.id == mcp_server.id
      assert upd.name == mcp_server.name
      assert upd.url == "https://example.com"
    end

    test "it keeps existing header secrets when the obfuscated placeholder is sent" do
      admin = admin_user()
      {:ok, mcp_server} = Flows.upsert_mcp_server(%{
        name: "secret-mcp",
        url: "https://example.com",
        authentication: %{headers: [%{name: "Authorization", value: "super-secret"}]}
      }, admin)
      [existing_header] = mcp_server.authentication.headers

      {:ok, updated} = Flows.upsert_mcp_server(%{
        name: mcp_server.name,
        url: mcp_server.url,
        authentication: %{
          headers: [%{
            id: existing_header.id,
            name: "Authorization",
            value: Console.Schema.McpServer.obfuscated_header_value()
          }]
        }
      }, admin)

      [header] = updated.authentication.headers
      assert header.name == "Authorization"
      assert header.value == "super-secret"
    end

    test "it updates header secrets when a new value is sent" do
      admin = admin_user()
      {:ok, mcp_server} = Flows.upsert_mcp_server(%{
        name: "secret-mcp",
        url: "https://example.com",
        authentication: %{headers: [%{name: "Authorization", value: "super-secret"}]}
      }, admin)
      [existing_header] = mcp_server.authentication.headers

      {:ok, updated} = Flows.upsert_mcp_server(%{
        name: mcp_server.name,
        url: mcp_server.url,
        authentication: %{
          headers: [%{
            id: existing_header.id,
            name: "Authorization",
            value: "new-secret"
          }]
        }
      }, admin)

      [header] = updated.authentication.headers
      assert header.value == "new-secret"
    end

    test "nonwriters cannot grant themselves write access while updating an mcp_server" do
      user = insert(:user)
      mcp_server = insert(:mcp_server)

      {:error, _} = Flows.upsert_mcp_server(%{
        name: mcp_server.name,
        url: "https://example.com",
        write_bindings: [%{user_id: user.id}]
      }, user)

      persisted = Flows.get_mcp_server!(mcp_server.id) |> Console.Repo.preload(:write_bindings)

      assert persisted.url == mcp_server.url
      refute Enum.any?(persisted.write_bindings, & &1.user_id == user.id)
    end

    test "writers can update mcp_server bindings" do
      writer = insert(:user)
      other = insert(:user)
      mcp_server = insert(:mcp_server, write_bindings: [%{user_id: writer.id}])

      {:ok, updated} = Flows.upsert_mcp_server(%{
        name: mcp_server.name,
        url: mcp_server.url,
        write_bindings: [
          %{user_id: writer.id},
          %{user_id: other.id}
        ]
      }, writer)

      updated = Console.Repo.preload(updated, :write_bindings)

      assert Enum.any?(updated.write_bindings, & &1.user_id == writer.id)
      assert Enum.any?(updated.write_bindings, & &1.user_id == other.id)
    end

    test "project writers can upsert a mcp_server" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, mcp_server} = Flows.upsert_mcp_server(%{
        name: "test",
        url: "https://example.com",
        project_id: project.id
      }, user)

      assert mcp_server.name == "test"
      assert mcp_server.url == "https://example.com"
    end

    test "non-admins cannot upsert a mcp server" do
      {:error, _} = Flows.upsert_mcp_server(%{name: "test", url: "https://example.com"}, insert(:user))
    end
  end

  describe "delete_mcp_server/2" do
    test "writers can delete a mcp_server" do
      user = insert(:user)
      mcp_server = insert(:mcp_server, write_bindings: [%{user_id: user.id}])

      {:ok, del} = Flows.delete_mcp_server(mcp_server.id, user)

      assert del.id == mcp_server.id

      refute refetch(mcp_server)
    end

    test "non writers cannot delete" do
      user = insert(:user)
      mcp_server = insert(:mcp_server)

      {:error, _} = Flows.delete_mcp_server(mcp_server.id, user)
    end
  end

  describe "upsert_preview_environment_template/2" do
    test "flow writers can create a preview environment template" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])
      svc = insert(:service, flow: flow, namespace: "test")

      {:ok, template} = Flows.upsert_preview_environment_template(%{
        name: "test",
        flow_id: flow.id,
        template: %{namespace: "test-blah"},
        reference_service_id: svc.id,
        preview_ttl: "1d"
      }, user)

      assert template.name == "test"
      assert template.flow_id == flow.id
      assert template.template.namespace == "test-blah"
      assert template.reference_service_id == svc.id
      assert template.preview_ttl == 86_400

      assert_receive {:event, %PubSub.PreviewEnvironmentTemplateCreated{item: ^template}}
    end

    test "flow writers can update a preview environment template" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])
      svc = insert(:service, flow: flow, namespace: "test")
      template = insert(:preview_environment_template,
        name: "test",
        template: %{namespace: "test-blah-blah"},
        reference_service: svc,
        flow: flow
      )

      {:ok, updated} = Flows.upsert_preview_environment_template(%{
        name: "test",
        flow_id: flow.id,
        template: %{namespace: "test-blah"},
        reference_service_id: svc.id
      }, user)

      assert updated.id == template.id
      assert updated.name == "test"
      assert updated.flow_id == flow.id
      assert updated.template.namespace == "test-blah"
      assert updated.reference_service_id == svc.id

      assert_receive {:event, %PubSub.PreviewEnvironmentTemplateUpdated{item: ^updated}}
    end

    test "preview environment templates must reference services in a flow" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])
      svc = insert(:service, namespace: "test")

      {:error, _} = Flows.upsert_preview_environment_template(%{
        name: "test",
        flow_id: flow.id,
        template: %{namespace: "test-blah", name: svc.name, helm: %{values: Jason.encode(%{image: "test"})}},
        reference_service_id: svc.id
      }, user)
    end

    test "preview environment templates must use a prefix of the reference service's namespace" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])
      svc = insert(:service, flow: flow, namespace: "test")

      {:error, _} = Flows.upsert_preview_environment_template(%{
        name: "test",
        flow_id: flow.id,
        template: %{namespace: "blah", helm: %{values: Jason.encode(%{image: "test"})}},
        reference_service_id: svc.id
      }, user)
    end

    test "non writers cannot create a preview environment template" do
      flow = insert(:flow)
      svc = insert(:service, flow: flow, namespace: "test")

      {:error, _} = Flows.upsert_preview_environment_template(%{
        name: "test",
        flow_id: flow.id,
        template: %{namespace: "test-blah"},
        reference_service_id: svc.id
      }, insert(:user))
    end
  end

  describe "delete_preview_environment_template/2" do
    test "writers can delete a preview environment template" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])
      template = insert(:preview_environment_template, flow: flow)

      {:ok, del} = Flows.delete_preview_environment_template(template.id, user)

      assert del.id == template.id
      refute refetch(template)
    end

    test "it will fail to delete if there are instances outstanding" do
      user = insert(:user)
      flow = insert(:flow, write_bindings: [%{user_id: user.id}])
      template = insert(:preview_environment_template, flow: flow)
      insert(:preview_environment_instance, template: template)

      {:error, _} = Flows.delete_preview_environment_template(template.id, user)
    end

    test "non-writers cannot delete" do
      template = insert(:preview_environment_template)
      {:error, _} = Flows.delete_preview_environment_template(template.id, insert(:user))
    end
  end
end
