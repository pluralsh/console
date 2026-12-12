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
end
