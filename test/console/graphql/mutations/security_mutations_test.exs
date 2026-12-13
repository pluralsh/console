defmodule Console.GraphQl.SecurityMutationsTest do
  use Console.DataCase, async: false
  alias Console.Schema.AccessToken
  alias Console.Services.Users

  setup do
    insert(:deployment_settings, name: "global")
    :ok
  end

  describe "security settings" do
    test "are off by default" do
      {:ok, %{data: %{"deploymentSettings" => %{"security" => security}}}} = run_query("""
        query { deploymentSettings { security { prohibitStaticTokens } } }
      """, %{}, %{current_user: admin_user()})

      assert security in [nil, %{"prohibitStaticTokens" => false}]
      assert {:ok, _} = Users.create_api_access_token(%{}, insert(:user))
    end

    test "admins can prohibit static tokens, which refuses api requests to create them" do
      {:ok, %{data: %{"updateDeploymentSettings" => %{"security" => %{"prohibitStaticTokens" => true}}}}} = run_query("""
        mutation { updateDeploymentSettings(attributes: {security: {prohibitStaticTokens: true}}) { security { prohibitStaticTokens } } }
      """, %{}, %{current_user: admin_user()})
      Console.Cache.delete(:deployment_settings)

      user = insert(:user)
      {:ok, %{errors: [%{message: msg}]}} = run_query("""
        mutation { createAccessToken { id } }
      """, %{}, %{current_user: user})
      assert msg =~ "prohibited"

      sa = insert(:user, service_account: true)
      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation Create($id: ID!) { createServiceAccountToken(id: $id) { id } }
      """, %{"id" => sa.id}, %{current_user: admin_user()})

      refute Console.Repo.exists?(AccessToken)

      # the console's own tokens aren't api requests
      assert {:ok, _} = Users.create_access_token(%{}, user)
    end
  end

  describe "prohibitUnscopedTokens" do
    test "admins can prohibit unscoped tokens, which refuses api requests to create a token without scopes" do
      {:ok, %{data: %{"updateDeploymentSettings" => %{"security" => security}}}} = run_query("""
        mutation { updateDeploymentSettings(attributes: {security: {prohibitUnscopedTokens: true}}) { security { prohibitStaticTokens prohibitUnscopedTokens } } }
      """, %{}, %{current_user: admin_user()})
      Console.Cache.delete(:deployment_settings)

      assert security == %{"prohibitStaticTokens" => false, "prohibitUnscopedTokens" => true}

      user = insert(:user)
      {:ok, %{errors: [%{message: msg}]}} = run_query("""
        mutation { createAccessToken { id } }
      """, %{}, %{current_user: user})
      assert msg =~ "scopes"

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation { createAccessToken(scopes: []) { id } }
      """, %{}, %{current_user: user})

      sa = insert(:user, service_account: true)
      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation Create($id: ID!) { createServiceAccountToken(id: $id) { id } }
      """, %{"id" => sa.id}, %{current_user: admin_user()})

      refute Console.Repo.exists?(AccessToken)

      {:ok, %{data: %{"createAccessToken" => %{"id" => id, "scopes" => [_]}}}} = run_query("""
        mutation { createAccessToken(scopes: [{apis: ["updateServiceDeployment"]}]) { id scopes { apis } } }
      """, %{}, %{current_user: user})
      assert id

      {:ok, %{data: %{"createServiceAccountToken" => %{"id" => _}}}} = run_query("""
        mutation Create($id: ID!) { createServiceAccountToken(id: $id, scopes: [{api: "updateServiceDeployment"}]) { id } }
      """, %{"id" => sa.id}, %{current_user: admin_user()})

      # the console's own tokens aren't api requests
      assert {:ok, _} = Users.create_access_token(%{}, user)
    end

    test "unscoped tokens are allowed while it's off" do
      assert {:ok, _} = Users.create_api_access_token(%{}, insert(:user))
      assert {:ok, _} = Users.create_api_access_token(%{scopes: []}, insert(:user))
    end
  end

  describe "removeRootCredentials" do
    test "admins can wipe the management controller's user's tokens, and only those" do
      bot = insert(:user, email: "console@plural.sh")
      root = insert_list(2, :access_token, user: bot)
      other = insert(:access_token)

      # authenticate with one, so it's cached
      assert Users.get_by_token(hd(root).token)

      {:ok, %{data: %{"removeRootCredentials" => %{"deleted" => 2}}}} = run_query("""
        mutation { removeRootCredentials { deleted } }
      """, %{}, %{current_user: admin_user()})

      refute Console.Repo.exists?(AccessToken.for_user(bot.id))
      assert Console.Repo.get(AccessToken, other.id)
      refute Users.get_by_token(hd(root).token), "a cached token stops working at once"
    end

    test "non admins can't" do
      bot = insert(:user, email: "console@plural.sh")
      insert(:access_token, user: bot)

      {:ok, %{errors: [_ | _]}} = run_query("mutation { removeRootCredentials { deleted } }", %{}, %{current_user: insert(:user)})
      assert Console.Repo.exists?(AccessToken.for_user(bot.id))
      assert {:error, _} = Users.remove_root_credentials(insert(:user))
    end
  end

  describe "wipeAccessTokens" do
    test "admins can wipe every access token" do
      tokens = insert_list(3, :access_token)
      assert Users.get_by_token(hd(tokens).token)

      {:ok, %{data: %{"wipeAccessTokens" => %{"deleted" => 3}}}} = run_query("""
        mutation { wipeAccessTokens { deleted } }
      """, %{}, %{current_user: admin_user()})

      refute Console.Repo.exists?(AccessToken)
      refute Users.get_by_token(hd(tokens).token)
    end

    test "non admins can't" do
      insert(:access_token)
      {:ok, %{errors: [_ | _]}} = run_query("mutation { wipeAccessTokens { deleted } }", %{}, %{current_user: insert(:user)})
      assert Console.Repo.exists?(AccessToken)
    end
  end

  describe "management credentials" do
    test "an admin can let the controller act as a user, and stop it" do
      prior = Application.get_env(:console, :mgmt_controller_subject)
      Application.put_env(:console, :mgmt_controller_subject, "system:serviceaccount:plrl-console:ctl")
      on_exit(fn -> Application.put_env(:console, :mgmt_controller_subject, prior) end)
      admin = admin_user()
      team = insert(:user, email: "team-b@example.com")

      {:ok, %{data: %{"ensureManagementCredential" => true}}} = run_query("""
        mutation { ensureManagementCredential(email: "team-b@example.com", scopes: ["cluster.read"]) }
      """, %{}, %{current_user: admin})

      assert %{scopes: ["cluster.read"]} = Console.Federation.Mgmt.credential("team-b@example.com")
      assert Console.Federation.Mgmt.credential("team-b@example.com").user_id == team.id

      {:ok, %{data: %{"deleteManagementCredential" => true}}} = run_query("""
        mutation { deleteManagementCredential(email: "team-b@example.com") }
      """, %{}, %{current_user: admin})
      refute Console.Federation.Mgmt.credential("team-b@example.com")
    end

    test "nobody else can" do
      insert(:user, email: "team-b@example.com")

      {:ok, %{errors: [_ | _]}} = run_query("""
        mutation { ensureManagementCredential(email: "team-b@example.com") }
      """, %{}, %{current_user: insert(:user)})
    end
  end
end
