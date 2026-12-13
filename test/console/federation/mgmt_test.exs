defmodule Console.Federation.MgmtTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Federation.Mgmt
  alias Console.Deployments.Settings
  alias Console.Schema.FederatedCredential

  @sub "system:serviceaccount:plrl-console:console-operator-controller-manager"
  @issuer "https://oidc.eks.us-east-1.amazonaws.com/id/ABC"

  setup do
    prior = Application.get_env(:console, :mgmt_controller_subject)
    Application.put_env(:console, :mgmt_controller_subject, @sub)
    on_exit(fn -> Application.put_env(:console, :mgmt_controller_subject, prior) end)

    bot = insert(:user, email: "console@plural.sh")
    insert(:cluster, self: true)
    key = JOSE.JWK.generate_key({:ec, "P-256"})
    {:ok, bot: bot, key: key}
  end

  defp public(jwk, kid) do
    {_, pub} = JOSE.JWK.to_public_map(jwk)
    Map.merge(pub, %{"kid" => kid, "alg" => "ES256", "use" => "sig"})
  end

  defp sa_token(jwk, kid, opts \\ []) do
    now = System.system_time(:second)
    {ns, sa} = {"plrl-console", Keyword.get(opts, :sa, "console-operator-controller-manager")}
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

  # the management cluster's apiserver, as the console reaches it in cluster
  defp serve_apiserver(keys) do
    test = self()
    stub(Kazan.Server, :in_cluster, fn -> %Kazan.Server{url: "https://10.0.0.1", auth: %Kazan.Server.TokenAuth{token: "console-sa"}} end)
    stub(HTTPoison, :get, fn url, headers, _opts ->
      send(test, {:fetched, url})
      assert {"Authorization", "Bearer console-sa"} in headers
      case url do
        "https://10.0.0.1/.well-known/openid-configuration" ->
          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{"issuer" => @issuer, "jwks_uri" => "https://172.18.0.2:6443/openid/v1/jwks"})}}
        "https://10.0.0.1/openid/v1/jwks" ->
          {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{"keys" => keys.()})}}
      end
    end)
  end

  describe "seed/0" do
    test "pins the controller's service account and the bot", %{bot: bot} do
      {:ok, %FederatedCredential{} = cred} = Mgmt.seed()

      assert cred.mgmt
      assert cred.user_id == bot.id
      assert cred.aud == "plural-console"
      assert cred.jwks_source == :kubernetes
      assert FederatedCredential.allow?(cred, %{"sub" => @sub})
      refute FederatedCredential.allow?(cred, %{"sub" => @sub <> "x"})

      # idempotent
      {:ok, again} = Mgmt.seed()
      assert again.id == cred.id
    end

    test "is a no-op without a configured service account" do
      Application.put_env(:console, :mgmt_controller_subject, nil)
      assert {:ok, nil} = Mgmt.seed()
      refute Mgmt.credential()
    end
  end

  describe "exchange_token/2 for the console controller" do
    setup %{key: key} do
      serve_apiserver(fn -> [public(key, "k1")] end)
      {:ok, _} = Mgmt.seed()
      :ok
    end

    test "mints a console@plural.sh token for the controller's service account token", %{key: key, bot: bot} do
      assert {:ok, jwt} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
      assert {:ok, user, _} = Console.Guardian.resource_from_token(jwt)
      assert user.id == bot.id

      cred = Mgmt.credential()
      assert cred.issuer == @issuer
      assert [%{"kid" => "k1"}] = cred.jwks
      # the jwks is read from the apiserver itself, never the discovery document's in-cluster jwks_uri
      assert_received {:fetched, "https://10.0.0.1/openid/v1/jwks"}
      refute_received {:fetched, "https://172.18.0.2:6443/openid/v1/jwks"}
    end

    test "rejects other service accounts, audiences, issuers and keys", %{key: key} do
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", sa: "someone-else"), "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", aud: "plural-federation"), "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", iss: "https://evil.example.com"), "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(JOSE.JWK.generate_key({:ec, "P-256"}), "k1"), "console@plural.sh")
    end

    test "picks up a rotated key, at most once a minute", %{key: key} do
      {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")

      rotated = JOSE.JWK.generate_key({:ec, "P-256"})
      serve_apiserver(fn -> [public(key, "k1"), public(rotated, "k2")] end)

      # fetched under a minute ago, so an unknown key doesn't send the console back to the apiserver
      assert {:error, _} = Settings.exchange_token(sa_token(rotated, "k2"), "console@plural.sh")

      Mgmt.credential()
      |> Ecto.Changeset.change(jwks_fetched_at: DateTime.add(DateTime.utc_now(), -120, :second))
      |> Console.Repo.update!()

      assert {:ok, _} = Settings.exchange_token(sa_token(rotated, "k2"), "console@plural.sh")
      assert Mgmt.credential().jwks |> Enum.map(& &1["kid"]) |> Enum.sort() == ["k1", "k2"]
    end

    test "is never used to exchange for anyone else", %{key: key} do
      user = insert(:user)
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), user.email)
    end

    test "can't be edited through the api" do
      cred = Mgmt.credential()
      assert {:error, _} = Settings.update_federated_credential(%{claims_like: %{"sub" => ".*"}}, cred.id, admin_user())
    end
  end

  test "fails closed when the apiserver can't be reached", %{key: key} do
    stub(Kazan.Server, :in_cluster, fn -> %Kazan.Server{url: "https://10.0.0.1", auth: %Kazan.Server.TokenAuth{token: "t"}} end)
    stub(HTTPoison, :get, fn _, _, _ -> {:error, %HTTPoison.Error{reason: :econnrefused}} end)
    {:ok, _} = Mgmt.seed()

    assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
  end

  describe "an impersonated user other than console@plural.sh" do
    setup %{key: key} do
      prior = Application.get_env(:console, :mgmt_controller_user)
      Application.put_env(:console, :mgmt_controller_user, "robot@example.com")
      on_exit(fn -> Application.put_env(:console, :mgmt_controller_user, prior) end)

      robot = insert(:user, email: "robot@example.com")
      serve_apiserver(fn -> [public(key, "k1")] end)
      {:ok, cred} = Mgmt.seed()
      {:ok, robot: robot, cred: cred}
    end

    test "the credential is bound to it, and only it can be exchanged for", %{key: key, robot: robot, cred: cred} do
      assert cred.user_id == robot.id

      assert {:ok, jwt} = Settings.exchange_token(sa_token(key, "k1"), "robot@example.com")
      assert {:ok, %{id: id}, _} = Console.Guardian.resource_from_token(jwt)
      assert id == robot.id

      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
    end

    test "changing the configured user takes a reseed", %{key: key} do
      Application.put_env(:console, :mgmt_controller_user, "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")

      {:ok, _} = Mgmt.seed()
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
    end
  end

  describe "the controller acting as another user, for a NamespaceCredentials" do
    setup %{key: key} do
      serve_apiserver(fn -> [public(key, "k1")] end)
      {:ok, _} = Mgmt.seed()
      {:ok, admin: insert(:user, roles: %{admin: true}), team: insert(:user, email: "team-a@example.com")}
    end

    test "an admin lets the controller act as a user, with the scopes given", %{key: key, admin: admin, team: team} do
      scopes = ["cluster.read"]
      assert {:ok, %FederatedCredential{} = cred} = Mgmt.ensure(admin, "team-a@example.com", scopes)
      assert cred.mgmt
      assert cred.user_id == team.id
      assert cred.scopes == scopes
      assert FederatedCredential.allow?(cred, %{"sub" => @sub})
      refute FederatedCredential.allow?(cred, %{"sub" => @sub <> "x"})

      # the controller's token is exchanged for that user's, and for nobody else's
      assert {:ok, jwt} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")
      assert {:ok, %{id: id}, claims} = Console.Guardian.resource_from_token(jwt)
      assert id == team.id
      assert claims["scopes"] == scopes
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", sa: "somebody-else"), "team-a@example.com")

      # idempotent, and the scopes follow
      assert {:ok, again} = Mgmt.ensure(admin, "team-a@example.com", [])
      assert again.id == cred.id
      assert again.scopes == []
    end

    test "the controller's own credential is untouched", %{key: key, admin: admin} do
      {:ok, _} = Mgmt.ensure(admin, "team-a@example.com", [])
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
      assert Mgmt.credential().user_id != Mgmt.credential("team-a@example.com").user_id
    end

    test "only an admin may, and only for a user that exists", %{admin: admin, team: team} do
      assert {:error, "forbidden"} = Mgmt.ensure(team, "team-a@example.com", [])
      assert {:error, "forbidden"} = Mgmt.remove(team, "team-a@example.com")
      assert {:error, _} = Mgmt.ensure(admin, "nobody@example.com", [])
    end

    test "removing it stops the controller acting as them, but never as itself", %{key: key, admin: admin} do
      {:ok, _} = Mgmt.ensure(admin, "team-a@example.com", [])
      assert {:ok, _} = Mgmt.remove(admin, "team-a@example.com")
      refute Mgmt.credential("team-a@example.com")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "team-a@example.com")

      assert {:ok, nil} = Mgmt.remove(admin, "team-a@example.com")
      assert {:error, _} = Mgmt.remove(admin, "console@plural.sh")
      assert Mgmt.credential()
    end

    test "needs to know the controller's service account", %{admin: admin} do
      Application.put_env(:console, :mgmt_controller_subject, nil)
      assert {:error, _} = Mgmt.ensure(admin, "team-a@example.com", [])
    end
  end

  describe "bring your own keys" do
    test "a credential with static keys verifies without its issuer being reachable", %{key: key} do
      user = insert(:user)
      {:ok, _} = Settings.create_federated_credential(%{
        issuer: "https://private-cluster.internal",
        aud: "my-app",
        claims_like: %{"sub" => "system:serviceaccount:apps:ci"},
        scopes: ["cluster.read"],
        user_id: user.id,
        jwks_source: :static,
        jwks: [public(key, "k1")]
      }, admin_user())

      reject(&HTTPoison.get/3)

      now = System.system_time(:second)
      claims = %{"iss" => "https://private-cluster.internal", "sub" => "system:serviceaccount:apps:ci", "aud" => ["my-app"], "iat" => now, "exp" => now + 600}
      {_, good} = JOSE.JWT.sign(key, %{"alg" => "ES256", "kid" => "k1"}, claims) |> JOSE.JWS.compact()
      assert {:ok, jwt} = Settings.exchange_token(good, user.email)
      assert {:ok, %{id: id}, _} = Console.Guardian.resource_from_token(jwt)
      assert id == user.id

      {_, forged} = JOSE.JWT.sign(JOSE.JWK.generate_key({:ec, "P-256"}), %{"alg" => "ES256", "kid" => "k1"}, claims) |> JOSE.JWS.compact()
      assert {:error, _} = Settings.exchange_token(forged, user.email)
    end

    test "one credential's key never earns another credential's scopes", %{key: key} do
      user = insert(:user)
      other_key = JOSE.JWK.generate_key({:ec, "P-256"})
      base = %{issuer: "https://private-cluster.internal", aud: "my-app", user_id: user.id, jwks_source: :static}

      {:ok, _} = Settings.create_federated_credential(Map.merge(base, %{claims_like: %{"sub" => "low"}, scopes: ["cluster.read"], jwks: [public(key, "low")]}), admin_user())
      {:ok, _} = Settings.create_federated_credential(Map.merge(base, %{claims_like: %{"sub" => "high"}, scopes: ["cluster.write"], jwks: [public(other_key, "high")]}), admin_user())

      now = System.system_time(:second)
      # signed with the low credential's key, claiming the high credential's subject
      claims = %{"iss" => "https://private-cluster.internal", "sub" => "high", "aud" => ["my-app"], "iat" => now, "exp" => now + 600}
      {_, forged} = JOSE.JWT.sign(key, %{"alg" => "ES256", "kid" => "low"}, claims) |> JOSE.JWS.compact()
      assert {:error, _} = Settings.exchange_token(forged, user.email)

      {_, low} = JOSE.JWT.sign(key, %{"alg" => "ES256", "kid" => "low"}, %{claims | "sub" => "low"}) |> JOSE.JWS.compact()
      assert {:ok, jwt} = Settings.exchange_token(low, user.email)
      assert %{"scopes" => ["cluster.read"]} = Console.Guardian.peek(jwt).claims
    end

    test "an unreachable issuer doesn't fail a token a credential's own keys verify", %{key: key} do
      user = insert(:user)
      base = %{issuer: "https://private-cluster.internal", aud: "my-app", user_id: user.id, claims_like: %{"sub" => "ci"}}
      {:ok, _} = Settings.create_federated_credential(Map.merge(base, %{scopes: ["cluster.read"], jwks_source: :static, jwks: [public(key, "k1")]}), admin_user())
      {:ok, _} = Settings.create_federated_credential(Map.merge(base, %{scopes: ["cluster.write"]}), admin_user())

      expect(Console.OIDC.ProviderConfiguration, :fetch, fn _, _ -> {:error, :unreachable} end)

      now = System.system_time(:second)
      claims = %{"iss" => "https://private-cluster.internal", "sub" => "ci", "aud" => ["my-app"], "iat" => now, "exp" => now + 600}
      {_, token} = JOSE.JWT.sign(key, %{"alg" => "ES256", "kid" => "k1"}, claims) |> JOSE.JWS.compact()

      assert {:ok, jwt} = Settings.exchange_token(token, user.email)
      assert %{"scopes" => ["cluster.read"]} = Console.Guardian.peek(jwt).claims
    end

    test "static keys must be public and present" do
      user = insert(:user)
      {_, priv} = JOSE.JWK.to_map(JOSE.JWK.generate_key({:ec, "P-256"}))
      base = %{issuer: "https://x", claims_like: %{"sub" => "a"}, scopes: [], user_id: user.id, jwks_source: :static}

      assert {:error, _} = Settings.create_federated_credential(Map.put(base, :jwks, [Map.put(priv, "kid", "k")]), admin_user())
      assert {:error, _} = Settings.create_federated_credential(base, admin_user())
      assert {:error, _} = Settings.create_federated_credential(%{base | jwks_source: :kubernetes}, admin_user())
    end
  end
end
