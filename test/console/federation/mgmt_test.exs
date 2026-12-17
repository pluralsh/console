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

    @tag :capture_log
    test "rejects other service accounts, audiences, issuers and keys", %{key: key} do
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", sa: "someone-else"), "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", aud: "plural-federation"), "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1", iss: "https://evil.example.com"), "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(JOSE.JWK.generate_key({:ec, "P-256"}), "k1"), "console@plural.sh")
    end

    @tag :capture_log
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

    @tag :capture_log
    test "doesn't shadow ordinary federated credentials for console@plural.sh", %{key: key, bot: bot} do
      {:ok, _} = Settings.create_federated_credential(%{
        issuer: "https://token.actions.githubusercontent.com",
        claims_like: %{"sub" => "repo:pluralsh/console:ref:(refs/heads/main|refs/tags/.*)"},
        scopes: ["createPullRequest"],
        user_id: bot.id
      }, admin_user())

      now = System.system_time(:second)
      claims = %{
        "iss" => "https://token.actions.githubusercontent.com",
        "sub" => "repo:pluralsh/console:ref:refs/tags/go/deployment-operator/v0.6.82",
        "aud" => "https://github.com/pluralsh",
        "iat" => now, "exp" => now + 600
      }
      jwt = key |> JOSE.JWT.sign(%{"alg" => "ES256", "kid" => "k1"}, claims) |> JOSE.JWS.compact() |> elem(1)

      stub(Console.OIDC.ProviderConfiguration, :fetch, fn _, _ -> {:error, "unreachable"} end)
      # reaches the generic exchange (which can't reach github here) rather than failing as a non-controller token
      assert {:error, "invalid issuer url from jwt"} = Settings.exchange_token(jwt, "console@plural.sh")
    end

    test "stays unrestricted when a scoped credential matches the controller's token too", %{key: key, bot: bot} do
      {:ok, _} = Settings.create_federated_credential(%{
        issuer: @issuer,
        aud: "plural-console",
        claims_like: %{"sub" => ".*"},
        scopes: ["createPullRequest"],
        user_id: bot.id,
        jwks_source: :static,
        jwks: [public(key, "k1")]
      }, admin_user())

      assert {:ok, jwt} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
      assert {:ok, claims} = Console.Guardian.decode_and_verify(jwt)
      assert Map.get(claims, "scopes", []) == []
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

  @tag :capture_log
  test "fails closed when the apiserver can't be reached", %{key: key} do
    stub(Kazan.Server, :in_cluster, fn -> %Kazan.Server{url: "https://10.0.0.1", auth: %Kazan.Server.TokenAuth{token: "t"}} end)
    stub(HTTPoison, :get, fn _, _, _ -> {:error, %HTTPoison.Error{reason: :econnrefused}} end)
    {:ok, _} = Mgmt.seed()

    assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
  end

  describe "on a console which reaches its management cluster through KAS" do
    setup do
      prior = Application.get_env(:console, :cloud)
      Application.put_env(:console, :cloud, true)
      on_exit(fn -> Application.put_env(:console, :cloud, prior) end)
    end

    test "the keys are read through KAS as the bot, which is let read them by a group", %{key: key} do
      # never the apiserver this console is running in
      reject(&Kazan.Server.in_cluster/0)
      test = self()
      stub(HTTPoison, :get, fn url, headers, _opts ->
        send(test, {:fetched, url, headers})
        cond do
          String.ends_with?(url, "/.well-known/openid-configuration") ->
            {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{"issuer" => @issuer})}}
          String.ends_with?(url, "/openid/v1/jwks") ->
            {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(%{"keys" => [public(key, "k1")]})}}
        end
      end)

      {:ok, _} = Mgmt.seed()
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")

      assert_received {:fetched, url, headers}
      assert url =~ "/k8s-proxy/"
      {_, "Bearer plrl:" <> rest} = List.keyfind(headers, "Authorization", 0)
      [_, jwt] = String.split(rest, ":", parts: 2)
      {:ok, claims} = Console.Guardian.decode_and_verify(jwt)
      assert Mgmt.discovery_group() in claims["groups"]
    end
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

    @tag :capture_log
    test "changing the configured user takes a reseed", %{key: key} do
      Application.put_env(:console, :mgmt_controller_user, "console@plural.sh")
      assert {:error, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")

      {:ok, _} = Mgmt.seed()
      assert {:ok, _} = Settings.exchange_token(sa_token(key, "k1"), "console@plural.sh")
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
