defmodule Console.FederationScopingTest do
  use Console.DataCase, async: true
  alias Console.Federation
  alias Console.Federation.Workload
  alias Console.Schema.{Cluster, ClusterFederation}

  defp federated(cluster) do
    Console.Repo.insert!(%ClusterFederation{
      cluster_id: cluster.id,
      operator_namespace: "plrl",
      operator_sub: "system:serviceaccount:plrl:operator",
      digest: "d",
      trusted_keys: [],
      operator_keys: %{},
      lease_id: "lease",
      lease_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
      activated_at: DateTime.add(DateTime.utc_now(), -3600, :second)
    })
    cluster
  end

  defp principal(cluster, kind, id, scopes, ids) do
    {:ok, token, _} = Workload.mint(cluster, kind, id, scopes, ids)
    {:ok, %Cluster{} = p} = Workload.principal(token)
    p
  end

  defp stack_principal(cluster, run) do
    principal(cluster, "stack-run", run.id, ["stack_run.write", "stack_run.state"], [run.id, run.stack_id])
  end

  defp gql(query, cluster, vars \\ %{}),
    do: Absinthe.run(query, Console.ExternalGraphQl, variables: vars, context: %{cluster: cluster})

  defp denied?({:ok, %{errors: errors}}), do: Enum.any?(errors, &String.contains?(&1.message, "scopes"))
  defp denied?(_), do: false

  describe "stack runs" do
    setup do
      cluster = insert(:cluster) |> federated()
      stack = insert(:stack, cluster: cluster)
      run = insert(:stack_run, cluster: cluster, stack: stack, status: :running)
      other = insert(:stack_run, cluster: cluster, status: :running)
      step = insert(:run_step, run: run, index: 0)
      other_step = insert(:run_step, run: other, index: 0)
      {:ok, cluster: cluster, run: run, other: other, step: step, other_step: other_step,
       principal: stack_principal(cluster, run)}
    end

    @run "query($id: ID!) { stackRun(id: $id) { id status } }"

    test "can read and update their own run", %{principal: p, run: run} do
      assert {:ok, %{data: %{"stackRun" => %{"id" => id}}} = res} = gql(@run, p, %{"id" => run.id})
      assert id == run.id
      refute res[:errors]

      {:ok, %{data: %{"updateStackRun" => %{"id" => ^id}}}} =
        gql("mutation($id: ID!) { updateStackRun(id: $id, attributes: {status: RUNNING}) { id } }", p, %{"id" => run.id})
    end

    test "can't touch other runs on their cluster", %{principal: p, other: other} do
      assert denied?(gql(@run, p, %{"id" => other.id}))
      assert denied?(gql("mutation($id: ID!) { updateStackRun(id: $id, attributes: {status: RUNNING}) { id } }", p, %{"id" => other.id}))
    end

    test "can update their own steps and only those", %{principal: p, step: step, other_step: other} do
      q = "mutation($id: ID!) { updateRunStep(id: $id, attributes: {status: RUNNING}) { id } }"
      assert {:ok, %{data: %{"updateRunStep" => %{"id" => id}}}} = gql(q, p, %{"id" => step.id})
      assert id == step.id
      assert denied?(gql(q, p, %{"id" => other.id}))
    end

    test "can write their own logs and not other runs'", %{principal: p, step: step, other_step: other} do
      q = "mutation($id: ID!) { addRunLogs(stepId: $id, attributes: {logs: \"hi\"}) { id } }"
      assert {:ok, %{data: %{"addRunLogs" => %{"id" => _}}}} = gql(q, p, %{"id" => step.id})
      assert denied?(gql(q, p, %{"id" => other.id}))
    end

    test "can fetch the creds its steps act with", %{principal: p, run: run} do
      user = insert(:user)
      {:ok, _} = run |> Ecto.Changeset.change(actor_id: user.id) |> Console.Repo.update()

      assert {:ok, %{data: %{"stackRun" => %{"pluralCreds" => %{"token" => token}}}} = res} =
               gql("query($id: ID!) { stackRun(id: $id) { pluralCreds { token url } } }", p, %{"id" => run.id})
      refute res[:errors]
      assert {:ok, actor, claims} = Console.Guardian.resource_from_token(token)
      assert actor.id == user.id

      # the run's tools are handed it once, so it lasts as long as the operator lets a run, and the url is the console's
      # own, which the terraform provider passes on to the operators of the clusters it creates
      assert claims["exp"] - claims["iat"] >= 12 * 60 * 60
      %{"url" => url} = res.data["stackRun"]["pluralCreds"]
      assert url == Console.graphql_endpoint()
      refute url =~ "127.0.0.1"

      # and it stops being accepted as soon as the run is over
      {:ok, _} = run |> Ecto.Changeset.change(status: :successful) |> Console.Repo.update()
      assert {:error, _} = Console.Guardian.resource_from_token(token)
    end

    test "fail closed on fields nobody scoped for them", %{principal: p} do
      assert denied?(gql("{ clusterStackRuns(first: 5) { edges { node { id } } } }", p))
      assert denied?(gql("{ myCluster { id } }", p))
    end

    test "the operator is unrestricted", %{cluster: cluster, run: run} do
      {:ok, token, _} = Workload.mint(cluster, "operator", cluster.id, nil, nil)
      {:ok, op} = Workload.principal(token)

      assert {:ok, %{data: %{"clusterStackRuns" => %{"edges" => _}}} = res} =
               gql("{ clusterStackRuns(first: 5) { edges { node { id } } } }", op)
      refute res[:errors]
      assert {:ok, %{data: %{"stackRun" => %{"id" => _}}}} = gql(@run, op, %{"id" => run.id})
    end
  end

  describe "sentinel runs" do
    setup do
      cluster = insert(:cluster) |> federated()
      job = insert(:sentinel_run_job, cluster: cluster, status: :running)
      other = insert(:sentinel_run_job, cluster: cluster, status: :running)
      {:ok, job: job, other: other, principal: principal(cluster, "sentinel-run", job.id, ["sentinel_run_job.write"], [job.id])}
    end

    test "can read and report on their own job only", %{principal: p, job: job, other: other} do
      read = "query($id: ID!) { sentinelRunJob(id: $id) { id } }"
      write = "mutation($id: ID!) { updateSentinelRunJob(id: $id, attributes: {status: RUNNING}) { id } }"

      assert {:ok, %{data: %{"sentinelRunJob" => %{"id" => _}}}} = gql(read, p, %{"id" => job.id})
      assert {:ok, %{data: %{"updateSentinelRunJob" => %{"id" => _}}}} = gql(write, p, %{"id" => job.id})
      assert denied?(gql(read, p, %{"id" => other.id}))
      assert denied?(gql(write, p, %{"id" => other.id}))
      assert denied?(gql("{ clusterSentinelRunJobs(first: 5) { edges { node { id } } } }", p))
    end
  end

  describe "agent runs" do
    setup do
      cluster = insert(:cluster, allow_agents: true) |> federated()
      runtime = insert(:agent_runtime, cluster: cluster)
      run = insert(:agent_run, runtime: runtime, status: :running)
      other = insert(:agent_run, runtime: runtime, status: :running)
      {:ok, _} = runtime |> Ecto.Changeset.change(target_namespace: "agents") |> Console.Repo.update()
      scopes = ["agent_run.write", "agent_run.ai_proxy", "agent_run.workbench"]
      {:ok, run: run, other: other, principal: principal(cluster, "agent-run", run.id, scopes, [run.id])}
    end

    test "can read and update their own run and not others", %{principal: p, run: run, other: other} do
      read = "query($id: ID!) { agentRun(id: $id) { id } }"
      write = "mutation($id: ID!) { updateAgentRun(id: $id, attributes: {status: RUNNING}) { id } }"

      assert {:ok, %{data: %{"agentRun" => %{"id" => _}}}} = gql(read, p, %{"id" => run.id})
      assert {:ok, %{data: %{"updateAgentRun" => %{"id" => _}}}} = gql(write, p, %{"id" => run.id})
      assert denied?(gql(read, p, %{"id" => other.id}))

      assert {:ok, %{errors: [_ | _]}} = gql(write, p, %{"id" => other.id})
    end

    test "can create messages on their own run only", %{principal: p, run: run, other: other} do
      q = "mutation($id: ID!) { createAgentMessage(runId: $id, attributes: {message: \"hi\", role: USER}) { id } }"
      assert {:ok, %{data: %{"createAgentMessage" => %{"id" => _}}}} = gql(q, p, %{"id" => run.id})
      assert {:ok, %{errors: [_ | _]}} = gql(q, p, %{"id" => other.id})
    end

    test "can't reach the runtimes api", %{principal: p} do
      assert denied?(gql(~s|mutation { deleteAgentRuntime(id: "#{Ecto.UUID.generate()}") { id } }|, p))
    end
  end

  describe "devbox gateway and the narrowed deploy token" do
    setup do
      cluster = insert(:cluster) |> federated()
      {:ok, cluster: cluster, gateway: principal(cluster, "devbox-gateway", cluster.id, ["cluster.self"], [])}
    end

    test "can only ask which cluster it is", %{gateway: gw, cluster: cluster} do
      assert {:ok, %{data: %{"myCluster" => %{"id" => id}}}} = gql("{ myCluster { id } }", gw)
      assert id == cluster.id
      assert denied?(gql("{ clusterStackRuns(first: 5) { edges { node { id } } } }", gw))
    end

    test "a federated cluster's deploy token is narrowed to the same", %{cluster: cluster} do
      Console.conf(:local_cache).delete({:narrowed, cluster.id})
      narrowed = Federation.authenticate(cluster.deploy_token)

      assert {:ok, %{data: %{"myCluster" => %{"id" => _}}}} = gql("{ myCluster { id } }", narrowed)
      assert denied?(gql("{ clusterStackRuns(first: 5) { edges { node { id } } } }", narrowed))
    end

    test "an unfederated deploy token is still the whole cluster" do
      cluster = insert(:cluster)
      full = Federation.authenticate(cluster.deploy_token)
      assert {:ok, %{data: %{"clusterStackRuns" => _}}} = gql("{ clusterStackRuns(first: 5) { edges { node { id } } } }", full)
    end
  end

  describe "notification subscriptions" do
    test "workloads may subscribe, and only to the documents their clients build" do
      cluster = insert(:cluster) |> federated()
      run = insert(:stack_run, cluster: cluster, status: :running)
      p = stack_principal(cluster, run)

      doc = "subscription{deployAgentNotification{resource,resourceId,kick}}"
      assert {:ok, %{"subscribed" => _}} =
               Absinthe.run(doc, Console.ExternalGraphQl, context: %{cluster: p, pubsub: ConsoleWeb.Endpoint})

      assert Console.Federation.Documents.allowed_subscription?(["stack_run.write"], doc)
      refute Console.Federation.Documents.allowed_subscription?(["stack_run.write"], "subscription($id: ID!){agentRunDelta(id: $id){payload{id user{email}}}}")
      refute Console.Federation.Documents.allowed_subscription?(["cluster.self"], doc)
    end
  end

  describe "notifications" do
    test "scoped workloads only see notifications for their own resources" do
      cluster = insert(:cluster) |> federated()
      run = insert(:stack_run, cluster: cluster, status: :running)
      p = stack_principal(cluster, run)

      assert Workload.notification_allowed?(p, %{resource: :stack_run, resource_id: run.id})
      refute Workload.notification_allowed?(p, %{resource: :stack_run, resource_id: Ecto.UUID.generate()})
      refute Workload.notification_allowed?(p, %{resource: :service, resource_id: run.id})
      refute Workload.notification_allowed?(p, %{resource: :agent_run, resource_id: run.id})
      assert Workload.notification_allowed?(cluster, %{resource: :service, resource_id: "any"})
    end
  end
end
