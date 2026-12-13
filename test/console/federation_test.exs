defmodule Console.FederationTest do
  use Console.DataCase, async: true
  alias Console.Federation
  alias Console.Federation.{Keys, Workload, Identity, Registry}
  alias Console.Schema.{Cluster, ClusterFederation}

  @ns "plrl-deploy"
  @sa "deployment-operator"

  defp ec_key(), do: JOSE.JWK.generate_key({:ec, "P-256"})

  defp public(jwk, kid) do
    {_, pub} = JOSE.JWK.to_public_map(jwk)
    Map.merge(pub, %{"kid" => kid, "alg" => "ES256", "use" => "sig"})
  end

  defp sign(jwk, kid, claims) do
    header = Map.merge(%{"alg" => "ES256"}, kid && %{"kid" => kid} || %{})
    {_, token} = JOSE.JWT.sign(jwk, header, claims) |> JOSE.JWS.compact()
    token
  end

  defp sa_claims(opts) do
    now = System.system_time(:second)
    ns = Keyword.get(opts, :ns, @ns)
    sa = Keyword.get(opts, :sa, @sa)
    %{
      "iss" => "https://kubernetes.default.svc.cluster.local",
      "sub" => "system:serviceaccount:#{ns}:#{sa}",
      "aud" => [Keyword.get(opts, :aud, Federation.audience())],
      "iat" => now,
      "nbf" => now,
      "exp" => now + Keyword.get(opts, :ttl, 3600),
      "kubernetes.io" => %{
        "namespace" => ns,
        "serviceaccount" => %{"name" => sa, "uid" => Ecto.UUID.generate()},
        "pod" => %{"name" => Keyword.get(opts, :pod, "#{sa}-abc12"), "uid" => Ecto.UUID.generate()}
      }
    }
  end

  defp setup_cluster(_) do
    cluster = insert(:cluster)
    signing = ec_key()
    op = ec_key()
    jwks = %{"keys" => [public(signing, "k1")]}
    {:ok, cluster: cluster, signing: signing, op: op, jwks: jwks}
  end

  defp bootstrap_attrs(ctx, opts \\ []) do
    %{
      "jwks" => ctx.jwks,
      "sa_token" => sign(ctx.signing, "k1", sa_claims(opts)),
      "operator_key" => public(ctx.op, "op") |> Map.take(~w(kty crv x y)),
      "namespace" => Keyword.get(opts, :ns, @ns)
    }
  end

  # the operator's exchange which reports its workloads, ie starts using the full federated experience
  defp activate(ctx, lease) do
    op = sign(ctx.signing, "k1", sa_claims([]))
    workloads = %{"devbox-gateway" => %{"namespace" => @ns}}
    {:ok, _} = Federation.exchange(ctx.cluster.id, op, %{"lease_id" => lease, "workloads" => workloads})
    Console.conf(:local_cache).delete({:narrowed, ctx.cluster.id})
  end

  defp federate(ctx) do
    {:ok, %{lease: %{id: lease}}} = Federation.bootstrap(ctx.cluster, bootstrap_attrs(ctx))
    lease
  end

  defp publish_jws(ctx, cluster, payload) do
    payload = Map.merge(%{"cluster_id" => cluster.id, "iat" => System.system_time(:second)}, payload)
    sign(ctx.op, nil, payload)
  end

  describe "Keys.sanitize/1" do
    test "accepts public signing keys" do
      assert {:ok, [%{"kid" => "a"}]} = Keys.sanitize(%{"keys" => [public(ec_key(), "a")]})
    end

    test "rejects keys carrying private material" do
      {_, priv} = JOSE.JWK.to_map(ec_key())
      assert {:error, _} = Keys.sanitize(%{"keys" => [Map.put(priv, "kid", "a")]})
    end

    test "collapses a key listed twice but refuses two different keys with one kid" do
      key = public(ec_key(), "a")
      assert {:ok, [%{"kid" => "a"}]} = Keys.sanitize(%{"keys" => [key, key]})
      assert {:error, _} = Keys.sanitize(%{"keys" => [key, public(ec_key(), "a")]})
    end

    test "rejects keys without a kid, duplicate kids, symmetric keys and empty sets" do
      pub = public(ec_key(), "a") |> Map.delete("kid")
      assert {:error, _} = Keys.sanitize(%{"keys" => [pub]})
      assert {:error, _} = Keys.sanitize(%{"keys" => [public(ec_key(), "a"), public(ec_key(), "a")]})
      assert {:error, _} = Keys.sanitize(%{"keys" => [%{"kty" => "oct", "kid" => "a", "k" => "AAAA"}]})
      assert {:error, _} = Keys.sanitize(%{"keys" => []})
    end

    test "rejects small rsa keys and too many keys" do
      {_, rsa} = JOSE.JWK.generate_key({:rsa, 1024}) |> JOSE.JWK.to_public_map()
      assert {:error, _} = Keys.sanitize(%{"keys" => [Map.put(rsa, "kid", "a")]})

      keys = Enum.map(1..65, & public(ec_key(), "k#{&1}"))
      assert {:error, _} = Keys.sanitize(%{"keys" => keys})
    end
  end

  describe "Keys.digest/1" do
    test "is the sha256 of the sorted kids, which the operator computes the same way" do
      # the same vector is asserted by the operator's federation tests
      assert Keys.digest([%{"kid" => "b"}, %{"kid" => "a"}]) ==
               "1eb7c54d52831bbfe8942af0b1c56b7409523a59ed6ca99c1174fef7eb32c1b5"
    end
  end

  describe "Keys.verify/3" do
    test "verifies a token against the key named by its kid" do
      jwk = ec_key()
      keys = [public(jwk, "a")]
      assert {:ok, %{"sub" => _}} = Keys.verify(sign(jwk, "a", sa_claims([])), keys, "plural-federation")
    end

    test "rejects wrong audience, expiry, long lifetimes, unknown kids and foreign signatures" do
      jwk = ec_key()
      keys = [public(jwk, "a")]

      assert {:error, _} = Keys.verify(sign(jwk, "a", sa_claims(aud: "other")), keys, "plural-federation")
      assert {:error, _} = Keys.verify(sign(jwk, "a", sa_claims(ttl: -3600)), keys, "plural-federation")
      assert {:error, _} = Keys.verify(sign(jwk, "a", sa_claims(ttl: 10 * 3600)), keys, "plural-federation")
      assert {:error, _} = Keys.verify(sign(jwk, "b", sa_claims([])), keys, "plural-federation")
      assert {:error, _} = Keys.verify(sign(ec_key(), "a", sa_claims([])), keys, "plural-federation")
      assert {:error, _} = Keys.verify("not.a.jwt", keys, "plural-federation")
    end

    test "rejects tokens without exp and iat" do
      jwk = ec_key()
      claims = sa_claims([]) |> Map.drop(["iat"])
      assert {:error, _} = Keys.verify(sign(jwk, "a", claims), [public(jwk, "a")], "plural-federation")
    end
  end

  describe "bootstrap/2" do
    setup :setup_cluster

    test "registers a federation and hands out a lease", %{cluster: cluster} = ctx do
      assert {:ok, %{lease: %{id: id, expires_at: exp}, generation: 1, digest: digest}} =
               Federation.bootstrap(cluster, bootstrap_attrs(ctx))

      assert is_binary(id)
      assert DateTime.compare(exp, DateTime.utc_now()) == :gt
      assert digest == Keys.digest([public(ctx.signing, "k1")])

      fed = Federation.get(cluster.id)
      assert fed.operator_sub == "system:serviceaccount:#{@ns}:#{@sa}"
      assert fed.operator_namespace == @ns
    end

    test "while its lease is live, the operator it trusts gets its lease back and nobody else gets anything", %{cluster: cluster} = ctx do
      lease = federate(ctx)

      # the same operator, eg after losing the response: the lease it holds, not a new one
      assert {:ok, %{lease: %{id: ^lease}, generation: 1}} = Federation.bootstrap(cluster, bootstrap_attrs(ctx))

      # another operator key
      other_op = public(ec_key(), "op") |> Map.take(~w(kty crv x y))
      assert {:error, :lease_live, _} = Federation.bootstrap(cluster, %{bootstrap_attrs(ctx) | "operator_key" => other_op})

      # keys the console doesn't trust, even if the deploy token and the upload agree
      evil = ec_key()
      evil_ctx = %{ctx | signing: evil, jwks: %{"keys" => [public(evil, "k1")]}}
      assert {:error, :lease_live, _} = Federation.bootstrap(cluster, bootstrap_attrs(evil_ctx))

      assert Federation.get(cluster.id).lease_id == lease
    end

    test "can recover once the lease has lapsed, bumping the generation", %{cluster: cluster} = ctx do
      old = federate(ctx)
      expire_lease(cluster)

      assert {:ok, %{generation: 2, lease: %{id: new}}} = Federation.bootstrap(cluster, bootstrap_attrs(ctx))
      refute new == old
    end

    test "a recovery waits for approval when the cluster asks for it", %{cluster: cluster} = ctx do
      old = federate(ctx)
      fed = Federation.get(cluster.id)
      {:ok, _} = fed |> ClusterFederation.changeset(%{recovery: :approve}) |> Console.Repo.update()
      expire_lease(cluster)

      assert {:ok, %{status: "pending_approval"}} = Federation.bootstrap(cluster, bootstrap_attrs(ctx))
      assert Federation.get(cluster.id).lease_id == old

      admin = admin_user()
      assert {:ok, %{generation: 2, lease: %{id: new}}} = Federation.approve(cluster.id, admin)
      refute new == old
      assert Federation.get(cluster.id).pending == nil

      # the waiting operator picks up the approved lease on its next attempt
      assert {:ok, %{lease: %{id: ^new}}} = Federation.bootstrap(cluster, bootstrap_attrs(ctx))
    end

    test "rejects a service account token the uploaded keys don't verify", %{cluster: cluster} = ctx do
      attrs = %{bootstrap_attrs(ctx) | "sa_token" => sign(ec_key(), "k1", sa_claims([]))}
      assert {:error, _} = Federation.bootstrap(cluster, attrs)
      refute Federation.get(cluster.id)
    end

    test "rejects tokens from another namespace or for another audience", %{cluster: cluster} = ctx do
      attrs = %{bootstrap_attrs(ctx) | "namespace" => "elsewhere"}
      assert {:error, _} = Federation.bootstrap(cluster, attrs)

      attrs = %{bootstrap_attrs(ctx) | "sa_token" => sign(ctx.signing, "k1", sa_claims(aud: "plural-stack-run"))}
      assert {:error, _} = Federation.bootstrap(cluster, attrs)
    end

    test "rejects an operator key with private material", %{cluster: cluster} = ctx do
      {_, priv} = JOSE.JWK.to_map(ctx.op)
      attrs = %{bootstrap_attrs(ctx) | "operator_key" => priv}
      assert {:error, _} = Federation.bootstrap(cluster, attrs)
    end

    test "the operator's service account can't change on recovery", %{cluster: cluster} = ctx do
      federate(ctx)
      expire_lease(cluster)

      attrs = %{bootstrap_attrs(ctx) | "sa_token" => sign(ctx.signing, "k1", sa_claims(sa: "someone-else"))}
      assert {:error, _} = Federation.bootstrap(cluster, attrs)
    end
  end

  describe "exchange/3" do
    setup :setup_cluster

    test "mints an unrestricted operator token and renews the lease", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))

      assert {:ok, %{access_token: access, lease: %{id: ^lease}, generation: 1, publish_required: false}} =
               Federation.exchange(cluster.id, token, %{"lease_id" => lease})

      assert {:ok, %Cluster{id: id, scopes: nil, workload: %{kind: "operator"}}} = Workload.principal(access)
      assert id == cluster.id
    end

    test "flags when the operator's jwks has changed", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))

      assert {:ok, %{publish_required: true}} =
               Federation.exchange(cluster.id, token, %{"lease_id" => lease, "digest" => "stale"})
    end

    test "rejects a bad lease, foreign tokens and unfederated clusters", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))

      assert {:error, :lease_invalid, _} = Federation.exchange(cluster.id, token, %{"lease_id" => "nope"})
      assert {:error, :unauthorized, _} =
               Federation.exchange(cluster.id, sign(ec_key(), "k1", sa_claims([])), %{"lease_id" => lease})
      assert {:error, :unauthorized, _} =
               Federation.exchange(cluster.id, sign(ctx.signing, "k1", sa_claims(sa: "other")), %{"lease_id" => lease})
      assert {:error, :unauthorized, _} =
               Federation.exchange(cluster.id, sign(ctx.signing, "k1", sa_claims(aud: "plural-stack-run")), %{"lease_id" => lease})
      assert {:error, :not_federated, _} = Federation.exchange(insert(:cluster).id, token, %{"lease_id" => lease})
    end

    test "other clusters' federations don't verify this cluster's tokens", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      other = insert(:cluster)
      other_signing = ec_key()
      other_ctx = %{ctx | cluster: other, signing: other_signing, jwks: %{"keys" => [public(other_signing, "k1")]}}
      other_lease = federate(other_ctx)

      token = sign(ctx.signing, "k1", sa_claims([]))
      assert {:ok, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease})
      assert {:error, :unauthorized, _} = Federation.exchange(other.id, token, %{"lease_id" => other_lease})
    end
  end

  describe "publishing keys" do
    setup :setup_cluster

    test "a signed publish adds keys, and dropped keys keep verifying for a while", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      second = ec_key()
      both = %{"keys" => [public(ctx.signing, "k1"), public(second, "k2")]}

      jws = publish_jws(ctx, cluster, %{"generation" => 1, "jwks" => both})
      token = sign(ctx.signing, "k1", sa_claims([]))
      assert {:ok, %{generation: 2}} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})

      # the new key now authenticates the operator
      token2 = sign(second, "k2", sa_claims([]))
      assert {:ok, _} = Federation.exchange(cluster.id, token2, %{"lease_id" => lease})

      # and dropping the old one retires it rather than cutting it off
      only_new = %{"keys" => [public(second, "k2")]}
      jws = publish_jws(ctx, cluster, %{"generation" => 2, "jwks" => only_new})
      assert {:ok, %{generation: 3}} = Federation.exchange(cluster.id, token2, %{"lease_id" => lease, "publish" => jws})

      fed = Federation.get(cluster.id)
      assert Enum.find(fed.trusted_keys, & &1["jwk"]["kid"] == "k1")["state"] == "retiring"
      assert {:ok, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease})
    end

    test "retired keys stop verifying once their grace has passed", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      second = ec_key()
      jws = publish_jws(ctx, cluster, %{"generation" => 1, "jwks" => %{"keys" => [public(second, "k2")]}})
      token = sign(ctx.signing, "k1", sa_claims([]))
      assert {:ok, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})

      fed = Federation.get(cluster.id)
      later = DateTime.add(DateTime.utc_now(), 3 * 3600, :second)
      assert Keys.verifying_keys(fed, DateTime.utc_now()) |> Enum.map(& &1["kid"]) |> Enum.sort() == ["k1", "k2"]
      assert Keys.verifying_keys(fed, later) |> Enum.map(& &1["kid"]) == ["k2"]
    end

    test "publishes must be signed by the operator's key", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))
      forged = sign(ec_key(), nil, %{"cluster_id" => cluster.id, "iat" => System.system_time(:second), "generation" => 1,
                                      "jwks" => %{"keys" => [public(ec_key(), "evil")]}})

      assert {:error, :unauthorized, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => forged})
    end

    test "a service account token alone can't publish", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))
      assert {:error, :unauthorized, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => "garbage"})
    end

    test "a publish for another cluster is rejected", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))
      jws = publish_jws(ctx, insert(:cluster), %{"generation" => 1, "jwks" => %{"keys" => [public(ec_key(), "evil")]}})
      assert {:error, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})
    end

    test "stale generations conflict, replays don't", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))
      new = ec_key()
      keys = %{"keys" => [public(ctx.signing, "k1"), public(new, "k2")]}

      jws = publish_jws(ctx, cluster, %{"generation" => 1, "jwks" => keys})
      assert {:ok, %{generation: 2}} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})
      # a lost response means the same publish arrives again
      assert {:ok, %{generation: 2}} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})

      other = %{"keys" => [public(ctx.signing, "k1"), public(ec_key(), "k3")]}
      stale = publish_jws(ctx, cluster, %{"generation" => 1, "jwks" => other})
      assert {:error, :generation_conflict, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => stale})
    end

    test "stale publishes can't be replayed later", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))
      old = %{"cluster_id" => cluster.id, "iat" => System.system_time(:second) - 3600, "generation" => 1,
              "jwks" => %{"keys" => [public(ec_key(), "evil")]}}

      assert {:error, :stale_publish, _} =
               Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => sign(ctx.op, nil, old)})
    end
  end

  describe "operator key rotation" do
    setup :setup_cluster

    test "converges at every step of the two phase rotation", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      token = sign(ctx.signing, "k1", sa_claims([]))
      next = ec_key()
      next_pub = public(next, "op2") |> Map.take(~w(kty crv x y))

      # proposed signed by the current key, committed
      jws = publish_jws(ctx, cluster, %{"generation" => 1, "next_operator_key" => next_pub})
      assert {:ok, %{generation: 2}} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})

      # the response was lost, so the operator retries with the old key: a replay, not an error
      assert {:ok, %{generation: 2}} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => jws})

      # the old key can't do anything else any more
      key_jws = publish_jws(ctx, cluster, %{"generation" => 2, "jwks" => %{"keys" => [public(ec_key(), "evil")]}})
      assert {:error, :key_superseded, _} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => key_jws})

      # the new one can
      fresh = sign(next, nil, %{"cluster_id" => cluster.id, "iat" => System.system_time(:second), "generation" => 2,
                                "jwks" => %{"keys" => [public(ctx.signing, "k1"), public(ec_key(), "k9")]}})
      assert {:ok, %{generation: 3}} = Federation.exchange(cluster.id, token, %{"lease_id" => lease, "publish" => fresh})
    end
  end

  describe "narrow/1 and authenticate/1" do
    setup :setup_cluster

    test "deploy tokens are only narrowed once the operator has activated", %{cluster: cluster} = ctx do
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)

      lease = federate(ctx)
      activate(ctx, lease)

      assert %Cluster{scopes: [%{apis: apis}]} = Federation.authenticate(cluster.deploy_token)
      assert "cluster.self" in apis
      refute Federation.authenticate("deploy-nope")
      refute Federation.authenticate("garbage")
    end

    test "an old operator's deploy token is never narrowed, the federation is the rollout signal", %{cluster: cluster} do
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)
      refute Federation.narrowed?(cluster.id)
    end

    test "registering is not activating: a deploy token keeps working in full until the operator has used its federated token", %{cluster: cluster} = ctx do
      federate(ctx)
      Console.conf(:local_cache).delete({:narrowed, cluster.id})
      refute Federation.get(cluster.id).activated_at
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)

      # an exchange which doesn't report workloads isn't the full experience either
      op = sign(ctx.signing, "k1", sa_claims([]))
      {:ok, _} = Federation.exchange(cluster.id, op, %{"lease_id" => Federation.get(cluster.id).lease_id})
      Console.conf(:local_cache).delete({:narrowed, cluster.id})
      refute Federation.get(cluster.id).activated_at
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)
    end

    test "narrowing waits out the grace period after the operator activates", %{cluster: cluster} = ctx do
      prior = Application.get_env(:console, :federation_narrow_grace)
      Application.put_env(:console, :federation_narrow_grace, 3600)
      on_exit(fn -> Application.put_env(:console, :federation_narrow_grace, prior) end)

      lease = federate(ctx)
      activate(ctx, lease)
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token), "runs an old operator started can finish"

      {:ok, _} = Federation.get(cluster.id) |> Ecto.Changeset.change(activated_at: DateTime.add(DateTime.utc_now(), -7200, :second)) |> Console.Repo.update()
      Console.conf(:local_cache).delete({:narrowed, cluster.id})
      assert %Cluster{scopes: [_]} = Federation.authenticate(cluster.deploy_token)
    end

    test "an operator which has to re-register proves itself again before its token narrows", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      activate(ctx, lease)
      assert Federation.get(cluster.id).activated_at

      expire_lease(cluster)
      {:ok, _} = Federation.bootstrap(cluster, bootstrap_attrs(ctx))
      Console.conf(:local_cache).delete({:narrowed, cluster.id})

      refute Federation.get(cluster.id).activated_at
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)
    end

    test "an operator rolled back to an old build gets its deploy token back once the lease lapses", %{cluster: cluster} = ctx do
      lease = federate(ctx)
      activate(ctx, lease)
      assert %Cluster{scopes: [_]} = Federation.authenticate(cluster.deploy_token)

      expire_lease(cluster)
      Console.conf(:local_cache).delete({:narrowed, cluster.id})
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)
    end

    test "unfederating restores the full deploy token", %{cluster: cluster} = ctx do
      federate(ctx)
      assert {:ok, _} = Federation.unfederate(cluster.id, admin_user())
      assert %Cluster{scopes: nil} = Federation.authenticate(cluster.deploy_token)
      refute Federation.get(cluster.id)
    end

    test "only those who can write the cluster may unfederate it", %{cluster: cluster} = ctx do
      federate(ctx)
      assert {:error, _} = Federation.unfederate(cluster.id, insert(:user))
      assert Federation.get(cluster.id)
    end
  end

  describe "exchange_workload/3" do
    setup :setup_cluster

    setup ctx do
      federate(ctx)
      {:ok, ctx}
    end

    test "stack runs get a token bound to their run and stack", %{cluster: cluster} = ctx do
      stack = insert(:stack, cluster: cluster)
      run = insert(:stack_run, cluster: cluster, stack: stack, status: :running)
      sa = sign(ctx.signing, "k1", sa_claims(sa: "plrl-stack-run", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"))

      assert {:ok, %{access_token: token}} = Federation.exchange_workload("stack-run", run.id, sa)
      assert {:ok, %Cluster{scopes: [scope], workload: %{kind: "stack-run"}}} = Workload.principal(token)
      assert "stack_run.write" in scope.apis
      assert Enum.sort(scope.ids) == Enum.sort([run.id, stack.id])
    end

    test "rejects the wrong pod, service account, namespace or audience", %{cluster: cluster} = ctx do
      run = insert(:stack_run, cluster: cluster, status: :running)
      other = insert(:stack_run, cluster: cluster, status: :running)
      good = [sa: "plrl-stack-run", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"]

      for {opts, why} <- [
        {Keyword.put(good, :pod, "stack-#{other.id}-xk2lq"), "another run's pod"},
        {Keyword.put(good, :pod, "stack-#{run.id}-"), "an empty pod suffix"},
        {Keyword.put(good, :sa, "plrl-sentinel-run"), "another kind's service account"},
        {Keyword.put(good, :ns, "elsewhere"), "another namespace"},
        {Keyword.put(good, :aud, "plural-sentinel-run"), "another audience"}
      ] do
        sa = sign(ctx.signing, "k1", sa_claims(opts))
        assert {:error, _, _} = Federation.exchange_workload("stack-run", run.id, sa), why
      end
    end

    test "terminal and unknown runs get nothing", %{cluster: cluster} = ctx do
      run = insert(:stack_run, cluster: cluster, status: :successful)
      sa = sign(ctx.signing, "k1", sa_claims(sa: "plrl-stack-run", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"))

      assert {:error, :forbidden, _} = Federation.exchange_workload("stack-run", run.id, sa)
      assert {:error, :forbidden, _} = Federation.exchange_workload("stack-run", Ecto.UUID.generate(), sa)
      assert {:error, :forbidden, _} = Federation.exchange_workload("stack-run", "not-a-uuid", sa)
      assert {:error, :forbidden, _} = Federation.exchange_workload("nope", run.id, sa)
    end

    test "a run on another cluster can't be claimed with this cluster's keys", ctx do
      run = insert(:stack_run, status: :running)
      sa = sign(ctx.signing, "k1", sa_claims(sa: "plrl-stack-run", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"))
      assert {:error, :not_federated, _} = Federation.exchange_workload("stack-run", run.id, sa)
    end

    test "sentinel runs", %{cluster: cluster} = ctx do
      job = insert(:sentinel_run_job, cluster: cluster, status: :running, job: nil)
      sa = sign(ctx.signing, "k1", sa_claims(sa: "plrl-sentinel-run", pod: "sentinel-#{job.id}-abcde", aud: "plural-sentinel-run"))

      assert {:ok, %{access_token: token}} = Federation.exchange_workload("sentinel-run", job.id, sa)
      assert {:ok, %Cluster{scopes: [%{apis: ["sentinel_run_job.write"], ids: [id]}]}} = Workload.principal(token)
      assert id == job.id

      {:ok, _} = job |> Ecto.Changeset.change(status: :success) |> Console.Repo.update()
      Console.conf(:local_cache).delete({:workload_live, "sentinel-run", job.id})
      assert {:error, :invalid_token} = Workload.principal(token)
    end

    test "a job spec's namespace and service account are the identity its run must present", %{cluster: cluster} = ctx do
      job = insert(:sentinel_run_job, cluster: cluster, status: :running, job: %{namespace: "sentinels", service_account: "irsa"})
      pod = "sentinel-#{job.id}-abcde"

      good = sign(ctx.signing, "k1", sa_claims(ns: "sentinels", sa: "irsa", pod: pod, aud: "plural-sentinel-run"))
      assert {:ok, _} = Federation.exchange_workload("sentinel-run", job.id, good)

      for opts <- [[ns: @ns, sa: "irsa"], [ns: "sentinels", sa: "plrl-sentinel-run"]] do
        bad = sign(ctx.signing, "k1", sa_claims(opts ++ [pod: pod, aud: "plural-sentinel-run"]))
        assert {:error, :unauthorized, _} = Federation.exchange_workload("sentinel-run", job.id, bad)
      end

      # a raw spec without a namespace of its own runs in the operator's, whatever the namespace field says
      raw = insert(:stack_run, cluster: cluster, status: :running, job_spec: %{namespace: "stacks", raw: "template:\n  spec:\n    serviceAccountName: raw-sa\n"})
      sa = sign(ctx.signing, "k1", sa_claims(ns: @ns, sa: "raw-sa", pod: "stack-#{raw.id}-x1", aud: "plural-stack-run"))
      assert {:ok, _} = Federation.exchange_workload("stack-run", raw.id, sa)

      stack = insert(:stack_run, cluster: cluster, status: :running, job_spec: %{namespace: "stacks", service_account: "tf"})
      sa = sign(ctx.signing, "k1", sa_claims(ns: "stacks", sa: "tf", pod: "stack-#{stack.id}-x1", aud: "plural-stack-run"))
      assert {:ok, _} = Federation.exchange_workload("stack-run", stack.id, sa)
    end

    test "a raw job spec's own namespace and service account are the ones expected", %{cluster: cluster} = ctx do
      raw = "template:\n  metadata:\n    namespace: from-raw\n  spec:\n    serviceAccountName: raw-sa\n"
      run = insert(:stack_run, cluster: cluster, status: :running, job_spec: %{namespace: "ignored", raw: raw})
      pod = "stack-#{run.id}-x1"

      good = sign(ctx.signing, "k1", sa_claims(ns: "from-raw", sa: "raw-sa", pod: pod, aud: "plural-stack-run"))
      assert {:ok, _} = Federation.exchange_workload("stack-run", run.id, good)

      bad = sign(ctx.signing, "k1", sa_claims(ns: "ignored", sa: "raw-sa", pod: pod, aud: "plural-stack-run"))
      assert {:error, :unauthorized, _} = Federation.exchange_workload("stack-run", run.id, bad)
    end

    test "an agent runtime switching back to the default service account clears the one it reported" do
      cluster = insert(:cluster, allow_agents: true)
      {:ok, rt} = Console.Deployments.Agents.upsert_agent_runtime(%{name: "rt", type: :claude, target_namespace: "agents", target_service_account: "irsa"}, cluster)
      assert rt.target_service_account == "irsa"

      {:ok, rt} = Console.Deployments.Agents.upsert_agent_runtime(%{name: "rt", type: :claude, target_namespace: "agents", target_service_account: ""}, cluster)
      assert rt.target_service_account == nil
    end

    test "agent runs expect the service account their runtime reports", %{cluster: cluster} = ctx do
      runtime = insert(:agent_runtime, cluster: cluster)
      {:ok, _} = runtime |> Ecto.Changeset.change(target_namespace: "agents", target_service_account: "agent-irsa") |> Console.Repo.update()
      run = insert(:agent_run, runtime: runtime, status: :running)

      good = sign(ctx.signing, "k1", sa_claims(ns: "agents", sa: "agent-irsa", pod: run.id, aud: "plural-agent-run"))
      assert {:ok, _} = Federation.exchange_workload("agent-run", run.id, good)

      default = sign(ctx.signing, "k1", sa_claims(ns: "agents", sa: "plrl-agent-run", pod: run.id, aud: "plural-agent-run"))
      assert {:error, :unauthorized, _} = Federation.exchange_workload("agent-run", run.id, default)
    end

    test "agent runs need their runtime's namespace and the exact pod", %{cluster: cluster} = ctx do
      runtime = insert(:agent_runtime, cluster: cluster)
      run = insert(:agent_run, runtime: runtime, status: :running)
      sa = sign(ctx.signing, "k1", sa_claims(ns: "agents", sa: "plrl-agent-run", pod: run.id, aud: "plural-agent-run"))

      assert {:error, :forbidden, _} = Federation.exchange_workload("agent-run", run.id, sa)

      {:ok, _} = runtime |> Ecto.Changeset.change(target_namespace: "agents") |> Console.Repo.update()
      assert {:ok, %{access_token: token}} = Federation.exchange_workload("agent-run", run.id, sa)
      assert {:ok, %Cluster{scopes: [%{ids: [id]}]}} = Workload.principal(token)
      assert id == run.id

      wrong_pod = sign(ctx.signing, "k1", sa_claims(ns: "agents", sa: "plrl-agent-run", pod: "#{run.id}-x", aud: "plural-agent-run"))
      assert {:error, :unauthorized, _} = Federation.exchange_workload("agent-run", run.id, wrong_pod)
    end

    test "workloads are verified against the identities the operator reports", %{cluster: cluster} = ctx do
      lease = Federation.get(cluster.id).lease_id
      op = sign(ctx.signing, "k1", sa_claims([]))

      workloads = %{
        "devbox-gateway" => %{"namespace" => "devboxes", "service_account" => "gw", "pod_prefix" => "my-gateway-"},
        "stack-run" => %{"service_account" => "stacks-sa"}
      }
      assert {:ok, _} = Federation.exchange(cluster.id, op, %{"lease_id" => lease, "workloads" => workloads})

      # the gateway, as the operator now deploys it
      good = sign(ctx.signing, "k1", sa_claims(ns: "devboxes", sa: "gw", pod: "my-gateway-5d8f-x2", aud: "plural-devbox-gateway"))
      assert {:ok, _} = Federation.exchange_workload("devbox-gateway", cluster.id, good)

      # the built in names no longer pass
      old = sign(ctx.signing, "k1", sa_claims(sa: "devbox-gateway", pod: "devbox-gateway-5d8f-x2", aud: "plural-devbox-gateway"))
      assert {:error, :unauthorized, _} = Federation.exchange_workload("devbox-gateway", cluster.id, old)

      # a stack run with no service account of its own runs as the reported default, in the operator's namespace
      run = insert(:stack_run, cluster: cluster, status: :running, job_spec: nil)
      sa = sign(ctx.signing, "k1", sa_claims(sa: "stacks-sa", pod: "stack-#{run.id}-x1", aud: "plural-stack-run"))
      assert {:ok, _} = Federation.exchange_workload("stack-run", run.id, sa)

      # an exchange which doesn't report them leaves them as they are
      assert {:ok, _} = Federation.exchange(cluster.id, op, %{"lease_id" => lease})
      assert {:ok, _} = Federation.exchange_workload("devbox-gateway", cluster.id, good)
    end

    test "malformed workload identities are refused", %{cluster: cluster} = ctx do
      lease = Federation.get(cluster.id).lease_id
      op = sign(ctx.signing, "k1", sa_claims([]))

      for workloads <- [
        %{"devbox-gateway" => %{"namespace" => "Not_A_Namespace"}},
        %{"devbox-gateway" => %{"pod_prefix" => "no-dash"}},
        %{"stack-run" => %{"pod_prefix" => "stack-"}},
        %{"nope" => %{"service_account" => "x"}},
        "not a map"
      ] do
        assert {:error, _} = Federation.exchange(cluster.id, op, %{"lease_id" => lease, "workloads" => workloads}), inspect(workloads)
      end

      assert Federation.get(cluster.id).workloads == %{}
    end

    test "the devbox gateway", %{cluster: cluster} = ctx do
      sa = sign(ctx.signing, "k1", sa_claims(sa: "devbox-gateway", pod: "devbox-gateway-7d9f-abc", aud: "plural-devbox-gateway"))

      assert {:ok, %{access_token: token}} = Federation.exchange_workload("devbox-gateway", cluster.id, sa)
      assert {:ok, %Cluster{scopes: [%{apis: ["cluster.self"]}]}} = Workload.principal(token)
    end
  end

  describe "Workload tokens" do
    setup :setup_cluster

    test "a stack run reaches its stack's terraform state, whether or not there is one yet", %{cluster: cluster} do
      alias Console.Deployments.Stacks.State
      stack = insert(:stack, cluster: cluster)
      other = insert(:stack, cluster: cluster)
      run = insert(:stack_run, cluster: cluster, stack: stack, status: :running)

      {:ok, token, _} = Workload.mint(cluster, "stack-run", run.id, ["stack_run.write", "stack_run.state"], [run.id, stack.id])
      {:ok, principal} = Workload.principal(token)
      # what the state controller does with the run's principal
      actor = %{principal | api: ["stack_run.state"]}

      # nothing stored yet
      assert {:ok, nil} = State.get_terraform_state(stack.id, actor)
      assert {:ok, _} = State.update_terraform_state("{}", nil, stack.id, actor)

      # and once it is, which is the state a destroy reads
      assert {:ok, %{state: "{}"}} = State.get_terraform_state(stack.id, actor)
      assert {:ok, _} = State.update_terraform_state("{\"v\": 2}", nil, stack.id, actor)
      assert {:ok, _} = State.lock_terraform_state(%{"id" => "lock-1"}, stack.id, actor)
      # a held lock still keeps out writes which don't carry it
      assert {:error, {:locked, _}} = State.update_terraform_state("{}", "someone-else", stack.id, actor)
      assert {:ok, _} = State.update_terraform_state("{\"v\": 3}", "lock-1", stack.id, actor)
      assert {:ok, _} = State.unlock_terraform_state(stack.id, actor)

      # never another stack's
      assert {:error, _} = State.get_terraform_state(other.id, actor)
      assert {:error, _} = State.update_terraform_state("{}", nil, other.id, actor)
    end

    # the git controller's scope plugs set the route's api on the principal, which is what these apply
    test "a stack or sentinel run can read the tarball of its own run, and only that", %{cluster: cluster} do
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      other_run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      job = insert(:sentinel_run_job, cluster: cluster, status: :pending)
      other_job = insert(:sentinel_run_job, cluster: cluster, status: :pending)

      {:ok, t1, _} = Workload.mint(cluster, "stack-run", run.id, ["stack_run.write", "stack_run.state"], [run.id, run.stack_id])
      {:ok, t2, _} = Workload.mint(cluster, "sentinel-run", job.id, ["sentinel_run_job.write"], [job.id])
      {:ok, stack} = Workload.principal(t1)
      {:ok, sentinel} = Workload.principal(t2)
      stack = %{stack | api: ~w(stack_run.read stack_run.write)}
      sentinel = %{sentinel | api: ~w(sentinel_run_job.read sentinel_run_job.write)}

      assert {:ok, _} = Console.Deployments.Stacks.authorized(run.id, stack)
      refute match?({:ok, _}, Console.Deployments.Stacks.authorized(other_run.id, stack))
      assert {:ok, _} = Console.Deployments.Sentinels.authorized_job(job.id, sentinel)
      refute match?({:ok, _}, Console.Deployments.Sentinels.authorized_job(other_job.id, sentinel))
    end

    test "unscoped workload tokens can't be minted", %{cluster: cluster} do
      assert {:error, _} = Workload.mint(cluster, "stack-run", "id", nil, nil)
      assert {:error, _} = Workload.mint(cluster, "stack-run", "id", [], nil)
      assert {:ok, _, _} = Workload.mint(cluster, "operator", cluster.id, nil, nil)
    end

    test "a non operator token claiming to be unrestricted is not", %{cluster: cluster} do
      {:ok, token, _} = Workload.mint(cluster, "operator", cluster.id, nil, nil)
      assert Workload.workload_token?(token)
      refute Workload.workload_token?("deploy-abc")

      # forge: sign claims for a run kind but with the unrestricted flag
      claims = %{"cluster_id" => cluster.id, "kind" => "stack-run", "wl_run" => "x", "scopes" => [], "ids" => [], "unrestricted" => true}
      {:ok, forged, _} = Console.Guardian.encode_and_sign(
        %Workload{cluster_id: cluster.id, kind: "stack-run", run_id: "x"}, claims, token_type: "workload", ttl: {5, :minute})
      assert {:error, :invalid_token} = Workload.principal(forged)
    end

    test "are never console logins" do
      cluster = insert(:cluster)
      {:ok, token, _} = Workload.mint(cluster, "operator", cluster.id, nil, nil)
      assert {:error, _} = Console.Guardian.resource_from_token(token)
    end

    test "bound?/2 only honors the ids of scoped principals", %{cluster: cluster} do
      scoped = %{cluster | scopes: [%Console.Schema.AccessToken.Scope{apis: ["a"], ids: ["x"]}]}
      assert Workload.bound?(scoped, "x")
      refute Workload.bound?(scoped, "y")
      assert Workload.bound?(cluster, "y")
    end
  end

  describe "Registry.register/2 and registered identities" do
    setup :setup_cluster

    setup ctx do
      federate(ctx)
      {:ok, ctx}
    end

    defp reg(kind, id, attrs), do: Map.merge(%{kind: kind, id: id, namespace: "ns-a", service_account: "sa-a"}, Map.new(attrs))

    test "a stack run is held to what the operator registered, not to conventions", %{cluster: cluster} = ctx do
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      assert {:ok, _} = Registry.register(cluster, reg("stack-run", run.id, pod_prefix: "stack-#{run.id}-"))

      good = sign(ctx.signing, "k1", sa_claims(ns: "ns-a", sa: "sa-a", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"))
      assert {:ok, _} = Federation.exchange_workload("stack-run", run.id, good)

      for bad <- [
        sa_claims(sa: "plrl-stack-run", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"),
        sa_claims(ns: "ns-a", sa: "sa-a", pod: "stack-#{Ecto.UUID.generate()}-xk2lq", aud: "plural-stack-run")
      ] do
        assert {:error, :unauthorized, _} = Federation.exchange_workload("stack-run", run.id, sign(ctx.signing, "k1", bad))
      end
    end

    test "registering again replaces the identity", %{cluster: cluster} = ctx do
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      {:ok, _} = Registry.register(cluster, reg("stack-run", run.id, pod_prefix: "stack-#{run.id}-"))
      {:ok, _} = Registry.register(cluster, reg("stack-run", run.id, pod_prefix: "stack-#{run.id}-", service_account: "sa-b"))

      assert %{service_account: "sa-b", pod_name: nil} = Console.Repo.reload(run).pod_identity
      moved = sign(ctx.signing, "k1", sa_claims(ns: "ns-a", sa: "sa-b", pod: "stack-#{run.id}-xk2lq", aud: "plural-stack-run"))
      assert {:ok, _} = Federation.exchange_workload("stack-run", run.id, moved)
    end

    test "sentinel runs", %{cluster: cluster} = ctx do
      job = insert(:sentinel_run_job, cluster: cluster, status: :pending)
      assert {:ok, _} = Registry.register(cluster, reg("sentinel-run", job.id, pod_prefix: "sentinel-#{job.id}-"))

      good = sign(ctx.signing, "k1", sa_claims(ns: "ns-a", sa: "sa-a", pod: "sentinel-#{job.id}-q", aud: "plural-sentinel-run"))
      assert {:ok, _} = Federation.exchange_workload("sentinel-run", job.id, good)
    end

    test "agent runs need no namespace on their runtime once registered", %{cluster: cluster} = ctx do
      runtime = insert(:agent_runtime, cluster: cluster, target_namespace: nil, target_service_account: nil)
      run = insert(:agent_run, runtime: runtime, status: :running)
      sa = sign(ctx.signing, "k1", sa_claims(ns: "ns-a", sa: "sa-a", pod: run.id, aud: "plural-agent-run"))

      assert {:error, :forbidden, _} = Federation.exchange_workload("agent-run", run.id, sa)
      assert {:ok, _} = Registry.register(cluster, reg("agent-run", run.id, pod_name: run.id))
      assert {:ok, _} = Federation.exchange_workload("agent-run", run.id, sa)

      other = sign(ctx.signing, "k1", sa_claims(ns: "ns-a", sa: "sa-a", pod: "#{run.id}-2", aud: "plural-agent-run"))
      assert {:error, :unauthorized, _} = Federation.exchange_workload("agent-run", run.id, other)
    end

    test "the devbox gateway", %{cluster: cluster} = ctx do
      assert {:ok, _} = Registry.register(cluster, reg("devbox-gateway", cluster.id, namespace: "devboxes", service_account: "gw", pod_prefix: "my-gateway-"))

      good = sign(ctx.signing, "k1", sa_claims(ns: "devboxes", sa: "gw", pod: "my-gateway-5d8f-x2", aud: "plural-devbox-gateway"))
      assert {:ok, _} = Federation.exchange_workload("devbox-gateway", cluster.id, good)
    end

    test "only the owning cluster can register a live workload", %{cluster: cluster} do
      other = insert(:cluster)
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      done = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :successful)

      assert {:error, _} = Registry.register(other, reg("stack-run", run.id, pod_prefix: "stack-#{run.id}-"))
      assert {:error, _} = Registry.register(cluster, reg("stack-run", done.id, pod_prefix: "stack-#{done.id}-"))
      assert {:error, _} = Registry.register(cluster, reg("stack-run", Ecto.UUID.generate(), pod_prefix: "stack-x-"))
      assert {:error, _} = Registry.register(cluster, reg("nope", run.id, pod_prefix: "x-"))
    end

    test "rejects malformed names and ambiguous pod rules", %{cluster: cluster} do
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)

      for attrs <- [
        [pod_prefix: "no-dash"], [],
        [pod_prefix: "stack-", pod_name: "stack-x"], [pod_name: "Not_Valid"],
        [pod_prefix: "stack-", namespace: "Bad_NS"], [pod_prefix: "stack-", service_account: ""]
      ] do
        assert {:error, _} = Registry.register(cluster, reg("stack-run", run.id, attrs)), inspect(attrs)
      end
    end

    test "a run's identity lives on the run, and the gateway's with its cluster", %{cluster: cluster} do
      run = insert(:stack_run, cluster: cluster, stack: insert(:stack, cluster: cluster), status: :running)
      {:ok, _} = Registry.register(cluster, reg("stack-run", run.id, pod_prefix: "stack-#{run.id}-"))
      {:ok, _} = Registry.register(cluster, reg("devbox-gateway", cluster.id, namespace: "devboxes", service_account: "gw", pod_prefix: "gw-"))

      assert %{namespace: "ns-a", service_account: "sa-a", pod_prefix: pre} = Console.Repo.reload(run).pod_identity
      assert pre == "stack-#{run.id}-"
      assert %{"devbox-gateway" => %{"namespace" => "devboxes", "service_account" => "gw", "pod_prefix" => "gw-"}} =
        Federation.get(cluster.id).workloads
    end

    test "the operator reporting its defaults leaves the registered gateway alone", %{cluster: cluster} = ctx do
      {:ok, _} = Registry.register(cluster, reg("devbox-gateway", cluster.id, namespace: "devboxes", service_account: "gw", pod_prefix: "gw-"))

      lease = Federation.get(cluster.id).lease_id
      op = sign(ctx.signing, "k1", sa_claims([]))
      assert {:ok, _} = Federation.exchange(cluster.id, op, %{"lease_id" => lease, "workloads" => %{"stack-run" => %{"service_account" => "x"}}})

      assert %{"devbox-gateway" => %{"service_account" => "gw"}, "stack-run" => _} = Federation.get(cluster.id).workloads
    end
  end

  describe "Identity" do
    test "kinds all resolve or fail closed" do
      for kind <- Identity.kinds(), do: assert {:error, _} = Identity.resolve(kind, Ecto.UUID.generate())
    end
  end

  defp expire_lease(cluster) do
    {:ok, _} =
      Federation.get(cluster.id)
      |> ClusterFederation.changeset(%{lease_expires_at: DateTime.add(DateTime.utc_now(), -60, :second)})
      |> Console.Repo.update()
  end
end
