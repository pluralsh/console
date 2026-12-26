defmodule Console.GraphQl.Deployments.GlobalQueriesTest do
  use Console.DataCase, async: true

  describe "globalServices" do
    test "admins can list all global services" do
      gs = insert_list(3, :global_service)

      {:ok, %{data: %{"globalServices" => found}}} = run_query("""
        query {
          globalServices(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal(gs)
    end

    test "it can search global services" do
      gs = insert(:global_service, name: "test")
      insert(:global_service, name: "other")

      {:ok, %{data: %{"globalServices" => found}}} = run_query("""
        query Search($q: String!) {
          globalServices(first: 5, q: $q) {
            edges { node { id } }
          }
        }
      """, %{"q" => "test"}, %{current_user: admin_user()})

      assert from_connection(found)
             |> ids_equal([gs])
    end

    test "it properly sql escapes search" do
      gs = insert(:global_service, name: "test")
      insert(:global_service, name: "other")

      {:ok, %{data: %{"globalServices" => _}}} = run_query("""
        query Search($q: String!) {
          globalServices(first: 5, q: $q) {
            edges { node { id } }
          }
        }
      """, %{"q" => "drop tables \"global_services\""}, %{current_user: admin_user()})

      assert refetch(gs)
    end

    test "project readers can list project global services" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      gs = insert_list(3, :global_service, project: project)
      insert_list(3, :global_service)

      {:ok, %{data: %{"globalServices" => found}}} = run_query("""
        query {
          globalServices(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal(gs)
    end

    test "non project readers cannot list global services" do
      user = insert(:user)
      project = insert(:project)
      insert_list(3, :global_service, project: project)
      insert_list(3, :global_service)

      {:ok, %{data: %{"globalServices" => found}}} = run_query("""
        query {
          globalServices(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> Enum.empty?()
    end
  end

  describe "globalService" do
    test "it can fetch a global service" do
      gs = insert(:global_service)

      {:ok, %{data: %{"globalService" => found}}} = run_query("""
        query Get($id: ID!) {
          globalService(id: $id) { id }
        }
      """, %{"id" => gs.id}, %{current_user: admin_user()})

      assert found["id"] == gs.id
    end

    test "project readers can fetch a global service" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      gs = insert(:global_service, project: project)

      {:ok, %{data: %{"globalService" => found}}} = run_query("""
        query Get($id: ID!) {
          globalService(id: $id) { id }
        }
      """, %{"id" => gs.id}, %{current_user: user})

      assert found["id"] == gs.id
    end

    test "only admins can read a global service template's helm values, like its configuration" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      helm = Console.Schema.Service.Helm.put_values(%Console.Schema.Service.Helm{chart: "chart"}, "secret: value")
      gs = insert(:global_service, project: project, template: insert(:service_template, helm: helm))

      query = """
        query Get($id: ID!) {
          globalService(id: $id) { template { helm { chart values } } }
        }
      """

      {:ok, %{data: %{"globalService" => found}}} = run_query(query, %{"id" => gs.id}, %{current_user: admin_user()})
      assert found["template"]["helm"]["values"] == "secret: value"

      {:ok, %{errors: [_ | _], data: %{"globalService" => found}}} = run_query(query, %{"id" => gs.id}, %{current_user: user})
      assert found["template"]["helm"]["chart"] == "chart"
      refute found["template"]["helm"]["values"]

      {:ok, %{errors: [_ | _]}} = run_query("""
        query Get($id: ID!) {
          globalService(id: $id) { template { configuration { name value } } }
        }
      """, %{"id" => gs.id}, %{current_user: user})
    end

    test "non project readers cannot fetch a global service" do
      user = insert(:user)
      project = insert(:project)
      gs = insert(:global_service, project: project)

      {:ok, %{errors: [_ | _]}} = run_query("""
        query Get($id: ID!) {
          globalService(id: $id) { id }
        }
      """, %{"id" => gs.id}, %{current_user: user})
    end
  end

  describe "managedNamespaces" do
    test "it can list managed namespaces" do
      ns = insert_list(3, :managed_namespace)

      {:ok, %{data: %{"managedNamespaces" => found}}} = run_query("""
        query {
          managedNamespaces(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: insert(:user)})

      assert from_connection(found)
             |> ids_equal(ns)
    end
  end

  describe "managedNamespace" do
    test "it can fetch a managed namespace" do
      ns = insert(:managed_namespace)

      {:ok, %{data: %{"managedNamespace" => found}}} = run_query("""
        query Get($id: ID!) {
          managedNamespace(id: $id) { id }
        }
      """, %{"id" => ns.id}, %{current_user: insert(:user)})

      assert found["id"] == ns.id
    end

    test "it can fetch a managed namespace by name" do
      ns = insert(:managed_namespace)

      {:ok, %{data: %{"managedNamespace" => found}}} = run_query("""
        query Get($name: String!) {
          managedNamespace(name: $name) { id }
        }
      """, %{"name" => ns.name}, %{current_user: insert(:user)})

      assert found["id"] == ns.id
    end

    test "a bound cluster can query a namespace" do
      ns = insert(:managed_namespace, target: %{tags: %{"tag" => "value"}})
      cluster = insert(:cluster, tags: [%{name: "tag", value: "value"}])

      {:ok, %{data: %{"managedNamespace" => found}}} = run_query("""
        query Get($id: ID!) {
          managedNamespace(id: $id) { id }
        }
      """, %{"id" => ns.id}, %{cluster: cluster})

      assert found["id"] == ns.id
    end

    test "non-bound clusters cannot query namespaces" do
      ns = insert(:managed_namespace, target: %{tags: %{"tag" => "value"}})
      cluster = insert(:cluster, tags: [%{name: "tag", value: "other"}])

      {:ok, %{errors: [_ | _]}} = run_query("""
        query Get($id: ID!) {
          managedNamespace(id: $id) { id }
        }
      """, %{"id" => ns.id}, %{cluster: cluster})
    end
  end

  describe "clusterManagedNamespaces" do
    test "it can list managed namespaces for a cluster" do
      cluster = insert(:cluster, distro: :eks, tags: [%{name: "test", value: "tag"}])

      first  = insert(:managed_namespace, target: %{tags: %{"test" => "tag"}})
      second = insert(:managed_namespace, target: %{distro: :eks})
      third  = insert(:managed_namespace)
      insert(:managed_namespace, target: %{tags: %{"ignore" => "tag"}})
      insert(:managed_namespace, target: %{distro: :aks})

      {:ok, %{data: %{"clusterManagedNamespaces" => found}}} = run_query("""
        query {
          clusterManagedNamespaces(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{cluster: cluster})

      assert from_connection(found)
             |> ids_equal([first, second, third])
    end
  end
end
