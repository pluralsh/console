defmodule Console.Federation.KubernetesTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Deployments.Settings
  alias Console.Federation.Kubernetes
  alias Console.Schema.FederatedCredential

  @issuer "https://oidc.eks.us-east-2.amazonaws.com/id/WORKLOAD"

  setup do
    insert(:user, email: "console@plural.sh")
    admin = insert(:user, roles: %{admin: true})
    user = insert(:user, email: "team-a@example.com")
    cluster = insert(:cluster)
    key = JOSE.JWK.generate_key({:ec, "P-256"})
    {:ok, admin: admin, user: user, cluster: cluster, key: key}
  end

  defp public(jwk, kid) do
    {_, pub} = JOSE.JWK.to_public_map(jwk)
    Map.merge(pub, %{"kid" => kid, "alg" => "ES256", "use" => "sig"})
  end

  defp sa_token(jwk, kid, opts \\ []) do
    now = System.system_time(:second)
    {ns, sa} = {Keyword.get(opts, :ns, "plrl-console"), Keyword.get(opts, :sa, "controller")}
    claims = %{
      "iss" => Keyword.get(opts, :iss, @issuer),
      "sub" => "system:serviceaccount:#{ns}:#{sa}",
      "aud" => [Keyword.get(opts, :aud, "plural-console")],
      "iat" => now,
      "exp" => now + 3600,
      "kubernetes.io" => %{
        "namespace" => ns,
        "serviceaccount" => %{"name" => sa},
        "pod" => %{"name" => "#{sa}-abc", "uid" => "uid"}
      }
    }
    {_, token} = JOSE.JWT.sign(jwk, %{"alg" => "ES256", "kid" => kid}, claims) |> JOSE.JWS.compact()
    token
  end

  # a cluster's apiserver, as the console reaches it, which is through KAS
  defp serve_apiserver(keys) do
    test = self()
    stub(HTTPoison, :get, fn url, headers, _opts ->
      send(test, {:fetched, url, headers})
      cond do
        String.ends_with?(url, "/.well-known/openid-configuration") ->
          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{"issuer" => @issuer})}}
        String.ends_with?(url, "/openid/v1/jwks") ->
          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{"keys" => keys.()})}}
      end
    end)
  end

  defp credential(admin, user, cluster, attrs \\ %{}) do
    Settings.create_federated_credential(Map.merge(%{
      user_id: user.id,
      scopes: [],
      kubernetes: %{cluster_id: cluster.id, namespace: "plrl-console", service_account: "controller"}
    }, attrs), admin)
  end

  describe "creating a credential for a service account" do
    test "its keys come from the cluster and only that account is let in", %{admin: admin, user: user, cluster: cluster} do
      assert {:ok, %FederatedCredential{} = cred} = credential(admin, user, cluster, %{aud: "plural-console"})

      assert cred.jwks_source == :kubernetes
      assert cred.issuer == FederatedCredential.placeholder_issuer()
      assert cred.kubernetes.cluster_id == cluster.id
      refute cred.mgmt
      assert FederatedCredential.allow?(cred, %{"sub" => "system:serviceaccount:plrl-console:controller"})
      refute FederatedCredential.allow?(cred, %{"sub" => "system:serviceaccount:plrl-console:controller-2"})
      refute FederatedCredential.allow?(cred, %{"sub" => "system:serviceaccount:other:controller"})
    end

    test "needs all of the account, and an admin", %{admin: admin, user: user, cluster: cluster} do
      assert {:error, _} = credential(admin, user, cluster, %{kubernetes: %{cluster_id: cluster.id, namespace: "ns"}})
      assert {:error, _} = credential(admin, user, cluster, %{kubernetes: %{cluster_id: cluster.id, namespace: "Bad_NS", service_account: "sa"}})
      assert {:error, _} = credential(user, user, cluster)
    end

    test "is made as the controller asks, with neither an issuer nor scopes", %{admin: admin, user: user, cluster: cluster, key: key} do
      serve_apiserver(fn -> [public(key, "k1")] end)

      # what go/client sends for a NamespaceCredentials' federation: both left out, as an empty list is, and claimsLike "{}"
      {:ok, %{data: %{"createFederatedCredential" => %{"id" => id, "scopes" => scopes, "kubernetes" => kube}} = data}} =
        run_query("""
          mutation Create($attributes: FederatedCredentialAttributes!) {
            createFederatedCredential(attributes: $attributes) { id scopes kubernetes { clusterId namespace serviceAccount } }
          }
        """, %{"attributes" => %{
          "aud" => "plural-console",
          "claimsLike" => "{}",
          "userId" => user.id,
          "kubernetes" => %{"clusterId" => cluster.id, "namespace" => "plrl-console", "serviceAccount" => "controller"}
        }}, %{current_user: admin})
        |> then(fn {:ok, res} -> {:ok, %{data: res.data, errors: Map.get(res, :errors)}} end)

      refute data["errors"]
      assert scopes == []
      assert kube == %{"clusterId" => cluster.id, "namespace" => "plrl-console", "serviceAccount" => "controller"}
      assert Console.Repo.get(FederatedCredential, id)

      # and it works, which is what a NamespaceCredentials needs of it
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
    end

    test "other credentials can't claim kubernetes keys", %{admin: admin, user: user} do
      assert {:error, _} = Settings.create_federated_credential(
        %{user_id: user.id, scopes: [], issuer: "https://x", claims_like: %{}, jwks_source: :kubernetes}, admin)
    end
  end

  describe "exchanging a service account's token" do
    setup %{admin: admin, user: user, cluster: cluster, key: key} do
      serve_apiserver(fn -> [public(key, "k1")] end)
      {:ok, cred} = credential(admin, user, cluster, %{aud: "plural-console", scopes: ["cluster.read"]})
      {:ok, cred: cred}
    end

    test "is for the user, through the cluster's keys, read through KAS", %{key: key, user: user, cluster: cluster} do
      assert {:ok, jwt} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      assert {:ok, %{id: id}, claims} = Console.Guardian.resource_from_token(jwt)
      assert id == user.id
      assert claims["scopes"] == ["cluster.read"]

      # the discovery document and keys, both through KAS as the bot for this cluster
      assert_received {:fetched, discovery, headers}
      assert discovery =~ "/k8s-proxy/.well-known/openid-configuration"
      assert Enum.any?(headers, fn {k, v} -> k == "Authorization" and String.starts_with?(v, "Bearer plrl:#{cluster.id}:") end)
      assert_received {:fetched, jwks, _}
      assert jwks =~ "/k8s-proxy/openid/v1/jwks"

      # as the bot, let read the issuer's documents by the group the operator's chart binds
      {_, "Bearer plrl:" <> rest} = List.keyfind(headers, "Authorization", 0)
      [_, jwt] = String.split(rest, ":", parts: 2)
      {:ok, bot_claims} = Console.Guardian.decode_and_verify(jwt)
      assert Console.Federation.Mgmt.discovery_group() in bot_claims["groups"]
    end

    test "the keys are read once, and again when a token names one it hasn't seen", %{key: key} do
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      assert_received {:fetched, _, _}
      assert_received {:fetched, _, _}

      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      refute_received {:fetched, _, _}

      # a rotation: the cluster now signs with a new key, which the credential fetches once the cache has had a minute
      rotated = JOSE.JWK.generate_key({:ec, "P-256"})
      serve_apiserver(fn -> [public(key, "k1"), public(rotated, "k2")] end)
      Console.Repo.update_all(FederatedCredential, set: [jwks_fetched_at: DateTime.add(DateTime.utc_now(), -120, :second)])
      assert {:ok, _} = Settings.exchange_token(sa_token(rotated, "k2"), "team-a@example.com")
    end

    test "is refused for another account, cluster issuer, audience, key or user", %{key: key} do
      other = JOSE.JWK.generate_key({:ec, "P-256"})

      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", sa: "somebody-else"), "team-a@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", ns: "other"), "team-a@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", iss: "https://impostor.example.com"), "team-a@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", aud: "something-else"), "team-a@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(other, "k1"), "team-a@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "nobody@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
    end

    @tag :capture_log
    test "fails closed when the cluster can't be reached", %{key: key, cred: cred} do
      Console.Repo.update_all(FederatedCredential, set: [jwks: nil, jwks_fetched_at: nil])
      stub(HTTPoison, :get, fn _, _, _ -> {:error, %HTTPoison.Error{reason: :econnrefused}} end)
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      assert Kubernetes.verify(Console.Repo.reload(cred), sa_token(key, "k1")) == {:error, "/.well-known/openid-configuration failed: :econnrefused"}
    end

    test "is through KAS for the management cluster too", %{admin: admin, user: user, key: key} do
      mgmt = insert(:cluster, self: true)
      {:ok, _} = credential(admin, user, mgmt, %{aud: "plural-console"})
      Console.Repo.delete_all(from(f in FederatedCredential, where: fragment("?->>'cluster_id' != ?", f.kubernetes, ^mgmt.id)))

      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      assert_received {:fetched, url, _}
      assert url =~ "/k8s-proxy/"
    end

    test "changing the account forgets what was read from the cluster", %{admin: admin, cred: cred, key: key, cluster: cluster} do
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      assert Console.Repo.reload(cred).jwks

      {:ok, updated} = Settings.update_federated_credential(%{
        kubernetes: %{cluster_id: cluster.id, namespace: "plrl-console", service_account: "other"}
      }, cred.id, admin)
      assert updated.issuer == FederatedCredential.placeholder_issuer()
      refute updated.jwks
    end
  end
end
