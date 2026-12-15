defmodule ConsoleWeb.ExternalGraphqlWSSocketTest do
  use Console.DataCase, async: true
  alias ConsoleWeb.ExternalGraphqlWSSocket, as: Socket
  alias Console.Federation.Workload
  alias Console.Schema.{Cluster, ClusterFederation}

  describe "lifetime/1" do
    test "the operator's connection isn't ended with its token, which lasts minutes" do
      operator = %Cluster{scopes: nil, workload: %{kind: "operator", run_id: "c", exp: System.system_time(:second) + 900}}
      assert Socket.lifetime(operator) == :federation
    end

    test "a scoped workload's lasts as long as its token" do
      cluster = insert(:cluster)
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      {:ok, token, _} = Workload.mint(cluster, "stack-run", run.id, ["stack_run.write"], [run.id])
      {:ok, scoped} = Workload.principal(token)

      assert scoped.workload.exp
      assert Socket.lifetime(scoped) == :token
    end

    test "a deploy token never expires, so its connection has no clock" do
      assert Socket.lifetime(%Cluster{scopes: nil, workload: nil}) == :none
    end
  end

  describe "an operator's connection" do
    test "is kept while its cluster is federated" do
      cluster = insert(:cluster)
      Console.Repo.insert!(%ClusterFederation{
        cluster_id: cluster.id, operator_namespace: "plrl-deploy", operator_sub: "system:serviceaccount:plrl-deploy:op",
        digest: "d", trusted_keys: [], operator_keys: %{}, lease_id: "l",
        lease_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second)
      })
      socket = %{assigns: %{}}

      assert {:ok, ^socket} = Socket.handle_message({:operator_check, cluster.id}, socket)
    end

    test "is ended once it isn't" do
      socket = %{assigns: %{}}
      assert {:stop, :normal, ^socket} = Socket.handle_message({:operator_check, Ecto.UUID.generate()}, socket)
    end
  end
end
