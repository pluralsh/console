defmodule ConsoleWeb.FederationControllerTest do
  use ConsoleWeb.ConnCase, async: true
  alias Console.Federation
  alias Console.Federation.Workload

  @ns "plrl-deploy"
  @stack_run_status Console.Federation.Documents.hash("query GetStackRunStatus ($id: ID!) {\n\tstackRun(id: $id) {\n\t\tid\n\t\tstatus\n\t}\n}\n")

  defp ec_key(), do: JOSE.JWK.generate_key({:ec, "P-256"})

  defp public(jwk, kid) do
    {_, pub} = JOSE.JWK.to_public_map(jwk)
    Map.merge(pub, %{"kid" => kid, "alg" => "ES256", "use" => "sig"})
  end

  defp sign(jwk, kid, claims) do
    {_, token} = JOSE.JWT.sign(jwk, %{"alg" => "ES256", "kid" => kid}, claims) |> JOSE.JWS.compact()
    token
  end

  defp sa_token(jwk, opts \\ []) do
    now = System.system_time(:second)
    sa = Keyword.get(opts, :sa, "deployment-operator")
    sign(jwk, "k1", %{
      "iss" => "https://kubernetes.default.svc",
      "sub" => "system:serviceaccount:#{@ns}:#{sa}",
      "aud" => [Keyword.get(opts, :aud, "plural-federation")],
      "iat" => now,
      "nbf" => now,
      "exp" => now + 3600,
      "kubernetes.io" => %{
        "namespace" => @ns,
        "serviceaccount" => %{"name" => sa, "uid" => "sa-uid"},
        "pod" => %{"name" => Keyword.get(opts, :pod, "#{sa}-abc"), "uid" => "pod-uid"}
      }
    })
  end

  defp deploy_auth(conn, token), do: put_req_header(conn, "authorization", "Token #{token}")
  defp bearer(conn, token), do: put_req_header(conn, "authorization", "Bearer #{token}")

  defp setup_federation(_) do
    cluster = insert(:cluster)
    signing = ec_key()
    op = ec_key()
    body = %{
      "jwks" => %{"keys" => [public(signing, "k1")]},
      "sa_token" => sa_token(signing),
      "operator_key" => public(op, "op") |> Map.take(~w(kty crv x y)),
      "namespace" => @ns
    }
    {:ok, cluster: cluster, signing: signing, op: op, body: body}
  end

  describe "POST /ext/v1/federation/bootstrap" do
    setup :setup_federation

    test "registers the federation for a deploy token", %{conn: conn, cluster: cluster, body: body} do
      res =
        conn
        |> deploy_auth(cluster.deploy_token)
        |> json_post("/ext/v1/federation/bootstrap", body)
        |> json_response(200)

      assert %{"lease" => %{"id" => _}, "generation" => 1, "digest" => _} = res
      assert Federation.get(cluster.id)
    end

    test "409s while the lease is live, unless it's the same operator", %{conn: conn, cluster: cluster, body: body} do
      {:ok, %{lease: %{id: lease}}} = Federation.bootstrap(cluster, body)

      assert %{"lease" => %{"id" => ^lease}} =
               conn |> deploy_auth(cluster.deploy_token) |> json_post("/ext/v1/federation/bootstrap", body) |> json_response(200)

      other = %{body | "operator_key" => public(ec_key(), "op") |> Map.take(~w(kty crv x y))}
      res =
        build_conn()
        |> deploy_auth(cluster.deploy_token)
        |> json_post("/ext/v1/federation/bootstrap", other)
        |> json_response(409)

      assert res["code"] == "lease_live"
    end

    test "needs a deploy token", %{conn: conn, cluster: cluster, body: body} do
      conn |> json_post("/ext/v1/federation/bootstrap", body) |> response(403)
      conn |> deploy_auth("deploy-nope") |> json_post("/ext/v1/federation/bootstrap", body) |> response(403)
      refute Federation.get(cluster.id)
    end

    test "workload tokens can't bootstrap", %{conn: conn, cluster: cluster, body: body} do
      {:ok, token, _} = Workload.mint(cluster, "operator", cluster.id, nil, nil)
      conn |> deploy_auth(token) |> json_post("/ext/v1/federation/bootstrap", body) |> response(403)
    end

    test "rejects bad input with a 400", %{conn: conn, cluster: cluster, body: body} do
      conn
      |> deploy_auth(cluster.deploy_token)
      |> json_post("/ext/v1/federation/bootstrap", %{body | "sa_token" => "nope"})
      |> json_response(400)
    end
  end

  describe "POST /ext/v1/federation/exchange" do
    setup :setup_federation

    setup %{cluster: cluster, body: body} do
      {:ok, %{lease: %{id: lease}}} = Federation.bootstrap(cluster, body)
      {:ok, lease: lease}
    end

    test "gives the operator a token for the whole cluster", %{conn: conn, cluster: cluster, signing: signing, lease: lease} do
      res =
        conn
        |> bearer(sa_token(signing))
        |> json_post("/ext/v1/federation/exchange", %{"cluster_id" => cluster.id, "lease_id" => lease})
        |> json_response(200)

      assert %{"access_token" => token, "lease" => %{"id" => ^lease}, "generation" => 1} = res

      %{"data" => %{"myCluster" => %{"id" => id}}} =
        build_conn()
        |> deploy_auth(token)
        |> json_post("/ext/gql", %{query: "{ myCluster { id } }"})
        |> json_response(200)

      assert id == cluster.id
    end

    test "401s for foreign tokens, wrong leases and missing tokens", %{conn: conn, cluster: cluster, signing: signing, lease: lease} do
      body = %{"cluster_id" => cluster.id, "lease_id" => lease}

      conn |> bearer(sa_token(ec_key())) |> json_post("/ext/v1/federation/exchange", body) |> json_response(401)
      conn |> bearer(sa_token(signing)) |> json_post("/ext/v1/federation/exchange", %{body | "lease_id" => "x"}) |> json_response(401)
      conn |> json_post("/ext/v1/federation/exchange", body) |> json_response(401)
    end

    test "404s for clusters that never federated", %{conn: conn, signing: signing, lease: lease} do
      conn
      |> bearer(sa_token(signing))
      |> json_post("/ext/v1/federation/exchange", %{"cluster_id" => insert(:cluster).id, "lease_id" => lease})
      |> json_response(404)
    end

    test "a cluster's deploy token is narrowed once its operator has activated, and not before", %{conn: conn, cluster: cluster, signing: signing, lease: lease} do
      # registered, but still on its deploy token: everything works as it always did
      Console.conf(:local_cache).delete({:narrowed, cluster.id})
      conn
      |> deploy_auth(cluster.deploy_token)
      |> json_post("/ext/gql", %{query: "{ clusterStackRuns(first: 1) { edges { node { id } } } }"})
      |> json_response(200)

      # the operator starts using the full experience
      body = %{"cluster_id" => cluster.id, "lease_id" => lease, "workloads" => %{"devbox-gateway" => %{"namespace" => @ns}}}
      build_conn() |> bearer(sa_token(signing)) |> json_post("/ext/v1/federation/exchange", body) |> json_response(200)
      Console.conf(:local_cache).delete({:narrowed, cluster.id})

      conn
      |> deploy_auth(cluster.deploy_token)
      |> json_post("/ext/gql", %{query: "{ clusterStackRuns(first: 1) { edges { node { id } } } }"})
      |> json_response(403)

      # KAS sends the generated MyCluster document verbatim
      my_cluster =
        File.read!("go/client/generated/persisted-queries/queries.json")
        |> Jason.decode!()
        |> Map.get("operations")
        |> Enum.find_value(fn {_, b} -> String.starts_with?(b, "query MyCluster {") && b end)

      %{"data" => %{"myCluster" => %{"id" => id}}} =
        build_conn()
        |> deploy_auth(cluster.deploy_token)
        |> json_post("/ext/gql", %{query: my_cluster})
        |> json_response(200)

      assert id == cluster.id
    end
  end

  describe "POST /ext/v1/exchange/:kind" do
    setup :setup_federation

    setup %{cluster: cluster, body: body} do
      {:ok, _} = Federation.bootstrap(cluster, body)
      :ok
    end

    test "gives a stack run a token which only reaches its own run", %{conn: conn, cluster: cluster, signing: signing} do
      stack = insert(:stack, cluster: cluster)
      run = insert(:stack_run, cluster: cluster, stack: stack, status: :running)
      other = insert(:stack_run, cluster: cluster, status: :running)
      sa = sa_token(signing, sa: "plrl-stack-run", pod: "stack-#{run.id}-abcde", aud: "plural-stack-run")

      %{"access_token" => token} =
        conn |> bearer(sa) |> json_post("/ext/v1/exchange/stack-run", %{"id" => run.id}) |> json_response(200)

      # the harness's persisted GetStackRunStatus document
      gql = fn id ->
        build_conn() |> deploy_auth(token)
        |> json_post("/ext/gql?documentId=#{@stack_run_status}", %{variables: %{id: id}})
        |> json_response(200)
      end

      assert %{"data" => %{"stackRun" => %{"id" => _}}} = gql.(run.id)
      assert %{"data" => %{"stackRun" => nil}, "errors" => [_ | _]} = gql.(other.id)

      # terraform state is reachable for its own stack only
      build_conn() |> basic(token) |> get("/ext/v1/states/terraform/#{stack.id}") |> response(204)
      build_conn() |> basic(token) |> get("/ext/v1/states/terraform/#{other.stack_id}") |> response(403)

      # and nothing else on the rest api
      build_conn() |> deploy_auth(token) |> get("/ext/v1/digests", %{id: Ecto.UUID.generate()}) |> response(403)
      build_conn() |> deploy_auth(token) |> json_post("/ext/v1/federation/bootstrap", %{}) |> response(403)
    end

    test "403s for runs the token isn't for", %{conn: conn, cluster: cluster, signing: signing} do
      run = insert(:stack_run, cluster: cluster, status: :running)
      other = insert(:stack_run, cluster: cluster, status: :running)
      sa = sa_token(signing, sa: "plrl-stack-run", pod: "stack-#{run.id}-abcde", aud: "plural-stack-run")

      conn |> bearer(sa) |> json_post("/ext/v1/exchange/stack-run", %{"id" => other.id}) |> json_response(401)
      conn |> bearer(sa) |> json_post("/ext/v1/exchange/stack-run", %{"id" => Ecto.UUID.generate()}) |> json_response(403)
      conn |> bearer(sa) |> json_post("/ext/v1/exchange/nope", %{"id" => run.id}) |> json_response(403)
      conn |> json_post("/ext/v1/exchange/stack-run", %{"id" => run.id}) |> json_response(401)
      conn |> bearer(sa) |> json_post("/ext/v1/exchange/stack-run", %{}) |> json_response(400)
    end

    test "tarballs are only for the bound run", %{conn: conn, cluster: cluster, signing: signing} do
      run = insert(:stack_run, cluster: cluster, status: :running)
      other = insert(:stack_run, cluster: cluster, status: :running)
      sa = sa_token(signing, sa: "plrl-stack-run", pod: "stack-#{run.id}-abcde", aud: "plural-stack-run")

      %{"access_token" => token} =
        conn |> bearer(sa) |> json_post("/ext/v1/exchange/stack-run", %{"id" => run.id}) |> json_response(200)

      build_conn() |> deploy_auth(token) |> get("/ext/v1/git/stacks/tarballs", %{id: other.id}) |> response(403)
    end
  end

  describe "the ai proxy" do
    setup :setup_federation

    setup %{cluster: cluster, body: body} do
      {:ok, _} = Federation.bootstrap(cluster, body)
      :ok
    end

    defp exchange_for(conn, signing, kind, id, opts),
      do: conn |> bearer(sa_token(signing, opts)) |> json_post("/ext/v1/exchange/#{kind}", %{"id" => id}) |> json_response(200)

    test "accepts agent runs and nobody else scoped", %{conn: conn, cluster: cluster, signing: signing} do
      runtime = insert(:agent_runtime, cluster: cluster)
      {:ok, _} = runtime |> Ecto.Changeset.change(target_namespace: "plrl-deploy") |> Console.Repo.update()
      run = insert(:agent_run, runtime: runtime, status: :running)
      stack_run = insert(:stack_run, cluster: cluster, status: :running)

      agent = exchange_for(conn, signing, "agent-run", run.id, sa: "plrl-agent-run", pod: run.id, aud: "plural-agent-run")
      stack = exchange_for(conn, signing, "stack-run", stack_run.id, sa: "plrl-stack-run", pod: "stack-#{stack_run.id}-abcde", aud: "plural-stack-run")

      body = %{model: "m", messages: []}
      # past the proxy's authentication, it fails on the instance having no proxy configured
      assert build_conn() |> bearer(agent["access_token"]) |> json_post("/ext/v1/ai/openai/v1/chat/completions", body) |> response(402)
      assert build_conn() |> bearer(stack["access_token"]) |> json_post("/ext/v1/ai/openai/v1/chat/completions", body) |> response(401)
      assert build_conn() |> json_post("/ext/v1/ai/openai/v1/chat/completions", body) |> response(401)
    end

    test "an agent run on an operator built before its documents changed can still fetch itself, and only with them", %{conn: conn, cluster: cluster, signing: signing} do
      runtime = insert(:agent_runtime, cluster: cluster)
      {:ok, _} = runtime |> Ecto.Changeset.change(target_namespace: "plrl-deploy") |> Console.Repo.update()
      run = insert(:agent_run, runtime: runtime, status: :running)
      %{"access_token" => token} = exchange_for(conn, signing, "agent-run", run.id, sa: "plrl-agent-run", pod: run.id, aud: "plural-agent-run")
      # GetAgentRun as operators built before #4819 send it
      pre_4819 = "sha256:ac1fbe20aefe634d9d6f19bb8eb390591bab29237bcf5f0558f5b249e784e087"

      ok = build_conn() |> deploy_auth(token) |> json_post("/ext/gql?documentId=#{pre_4819}", %{variables: %{id: run.id}})
      assert %{"data" => %{"agentRun" => %{"id" => id}}} = json_response(ok, 200)
      assert id == run.id

      # naming the approved document doesn't let other text through
      secrets = "query($id: ID!) { agentRun(id: $id) { runtime { cluster { id deployToken } } } }"
      build_conn() |> deploy_auth(token)
      |> json_post("/ext/gql?documentId=#{pre_4819}", %{query: secrets, variables: %{id: run.id}})
      |> json_response(403)
    end
  end

  describe "documents a scoped workload may run" do
    setup :setup_federation

    setup %{cluster: cluster, body: body, signing: signing} = ctx do
      {:ok, _} = Federation.bootstrap(cluster, body)
      run = insert(:stack_run, cluster: cluster, status: :running)
      sa = sa_token(signing, sa: "plrl-stack-run", pod: "stack-#{run.id}-abcde", aud: "plural-stack-run")
      %{"access_token" => token} =
        ctx.conn |> bearer(sa) |> json_post("/ext/v1/exchange/stack-run", %{"id" => run.id}) |> json_response(200)
      {:ok, run: run, token: token}
    end

    test "only the harness's own persisted documents", %{token: token, run: run} do
      ok = build_conn() |> deploy_auth(token) |> json_post("/ext/gql?documentId=#{@stack_run_status}", %{variables: %{id: run.id}})
      assert %{"data" => %{"stackRun" => %{"status" => _}}} = json_response(ok, 200)

      # sent verbatim, a persisted document is recognized by its hash
      text = "query GetStackRunStatus ($id: ID!) {\n\tstackRun(id: $id) {\n\t\tid\n\t\tstatus\n\t}\n}\n"
      ok = build_conn() |> deploy_auth(token) |> json_post("/ext/gql", %{query: text, variables: %{id: run.id}})
      assert %{"data" => %{"stackRun" => %{"status" => _}}} = json_response(ok, 200)

      # anything of its own, even for its own run, is refused before it runs
      for query <- [
        "query($id: ID!) { stackRun(id: $id) { id } }",
        "query($id: ID!) { stackRun(id: $id) { cluster { deployToken } } }",
        "{ myCluster { id } }"
      ] do
        build_conn() |> deploy_auth(token) |> json_post("/ext/gql", %{query: query, variables: %{id: run.id}}) |> json_response(403)
      end

      # persisted documents for other kinds of workload too
      my_cluster = Console.Federation.Documents.hash(File.read!("go/client/generated/persisted-queries/queries.json") |> Jason.decode!() |> Map.get("operations") |> Enum.find_value(fn {_, b} -> String.starts_with?(b, "query MyCluster {") && b end))
      build_conn() |> deploy_auth(token) |> json_post("/ext/gql?documentId=#{my_cluster}", %{}) |> json_response(403)
      build_conn() |> deploy_auth(token) |> json_post("/ext/gql", %{"_json" => [%{query: text}]}) |> json_response(403)
    end

    test "a gateway can't reach the cluster's service secrets through myCluster", %{conn: conn, cluster: cluster, signing: signing} do
      svc = insert(:service, cluster: cluster)
      ctx = insert(:service_context, secrets: [%{name: "s", value: "hunter2"}])
      Console.Repo.insert!(%Console.Schema.ServiceContextBinding{service_id: svc.id, context_id: ctx.id})
      {:ok, _} = cluster |> Ecto.Changeset.change(service_id: svc.id) |> Console.Repo.update()

      sa = sa_token(signing, sa: "devbox-gateway", pod: "devbox-gateway-abc", aud: "plural-devbox-gateway")
      %{"access_token" => gw} = conn |> bearer(sa) |> json_post("/ext/v1/exchange/devbox-gateway", %{"id" => cluster.id}) |> json_response(200)

      res =
        build_conn()
        |> deploy_auth(gw)
        |> json_post("/ext/gql", %{query: "{ myCluster { service { contexts { secrets { name value } } } } }"})
        |> response(403)

      refute res =~ "hunter2"
    end

    test "the main graphql api holds them to the same documents", %{token: token} do
      for query <- ["{ clusters(first: 5) { edges { node { id } } } }", "{ myCluster { id } }"] do
        build_conn() |> deploy_auth(token) |> json_post("/gql", %{query: query}) |> json_response(403)
      end
    end

    test "the operator itself is not limited", %{cluster: cluster} do
      {:ok, op, _} = Workload.mint(cluster, "operator", cluster.id, nil, nil)
      %{"data" => %{"myCluster" => %{"id" => _}}} =
        build_conn() |> deploy_auth(op) |> json_post("/ext/gql", %{query: "{ myCluster { id name } }"}) |> json_response(200)
    end
  end

  defp basic(conn, token),
    do: put_req_header(conn, "authorization", Plug.BasicAuth.encode_basic_auth("harness", token))
end
