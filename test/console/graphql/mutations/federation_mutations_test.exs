defmodule Console.GraphQl.FederationMutationsTest do
  use Console.DataCase, async: true
  alias Console.Federation
  alias Console.Schema.{ClusterFederation, Cluster}

  defp federate(cluster, attrs \\ %{}) do
    Console.Repo.insert!(struct(%ClusterFederation{
      cluster_id: cluster.id,
      operator_namespace: "plrl",
      operator_sub: "system:serviceaccount:plrl:operator",
      digest: "d",
      trusted_keys: [],
      operator_keys: %{},
      lease_id: "lease",
      lease_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second)
    }, attrs))
  end

  describe "unfederateCluster" do
    test "admins can remove a cluster's federation" do
      cluster = insert(:cluster)
      federate(cluster)

      {:ok, %{data: %{"unfederateCluster" => found}}} = run_query("""
        mutation Unfederate($id: ID!) {
          unfederateCluster(id: $id) { id federation { id } }
        }
      """, %{"id" => cluster.id}, %{current_user: admin_user()})

      assert found["id"] == cluster.id
      refute Federation.get(cluster.id)
    end

    test "those who can't write the cluster can't" do
      cluster = insert(:cluster)
      federate(cluster)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation Unfederate($id: ID!) {
          unfederateCluster(id: $id) { id }
        }
      """, %{"id" => cluster.id}, %{current_user: insert(:user)})

      assert Federation.get(cluster.id)
    end
  end

  describe "approveClusterFederation" do
    test "applies a recovery which was waiting" do
      cluster = insert(:cluster)
      key = JOSE.JWK.generate_key({:ec, "P-256"})
      {_, pub} = JOSE.JWK.to_public_map(key)
      pub = Map.merge(pub, %{"kid" => "k1", "alg" => "ES256", "use" => "sig"})

      federate(cluster, %{
        recovery: :approve,
        pending: %{
          "keys" => [pub],
          "operator_key" => Map.take(pub, ~w(kty crv x y)),
          "namespace" => "plrl",
          "sub" => "system:serviceaccount:plrl:operator",
          "issuer" => "https://kubernetes.default.svc"
        }
      })

      {:ok, %{data: %{"approveClusterFederation" => fed}}} = run_query("""
        mutation Approve($id: ID!) {
          approveClusterFederation(id: $id) { generation pendingRecovery recovery }
        }
      """, %{"id" => cluster.id}, %{current_user: admin_user()})

      assert fed["generation"] == 2
      assert fed["pendingRecovery"] == false
      assert fed["recovery"] == "APPROVE"
    end

    test "fails when there's nothing to approve" do
      cluster = insert(:cluster)
      federate(cluster)

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation Approve($id: ID!) {
          approveClusterFederation(id: $id) { generation }
        }
      """, %{"id" => cluster.id}, %{current_user: admin_user()})
    end
  end

  describe "setClusterFederationRecovery" do
    test "changes whether recoveries wait for approval" do
      cluster = insert(:cluster)
      federate(cluster)

      {:ok, %{data: %{"setClusterFederationRecovery" => fed}}} = run_query("""
        mutation Set($id: ID!) {
          setClusterFederationRecovery(id: $id, recovery: APPROVE) { recovery }
        }
      """, %{"id" => cluster.id}, %{current_user: admin_user()})

      assert fed["recovery"] == "APPROVE"
      assert Federation.get(cluster.id).recovery == :approve
    end
  end

  describe "Cluster.federation" do
    test "is visible to those who can read the cluster" do
      cluster = insert(:cluster)
      federate(cluster)

      {:ok, %{data: %{"cluster" => found}}} = run_query("""
        query Cluster($id: ID!) {
          cluster(id: $id) { id federation { generation operatorSub recovery pendingRecovery } }
        }
      """, %{"id" => cluster.id}, %{current_user: admin_user()})

      assert found["federation"]["operatorSub"] == "system:serviceaccount:plrl:operator"
      assert found["federation"]["recovery"] == "AUTO"
      assert found["federation"]["pendingRecovery"] == false
    end

    test "is null for a cluster which hasn't federated" do
      cluster = insert(:cluster)

      {:ok, %{data: %{"cluster" => found}}} = run_query("""
        query Cluster($id: ID!) {
          cluster(id: $id) { id federation { generation } }
        }
      """, %{"id" => cluster.id}, %{current_user: admin_user()})

      assert found["federation"] == nil
      assert %Cluster{} = Console.Repo.get(Cluster, cluster.id)
    end
  end
end
