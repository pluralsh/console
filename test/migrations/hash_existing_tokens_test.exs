defmodule Console.Migrations.HashExistingTokensTest do
  @moduledoc """
  Runs the real `HashExistingTokens` backfill against legacy plaintext rows and checks the app still accepts every
  token it hashed.
  """
  use Console.DataCase, async: false
  import Console.MigrationHelpers
  alias Console.Schema.{AccessToken, RefreshToken, BootstrapToken, DeployToken, Cluster, TokenHash}
  alias Console.Services.Users
  alias Console.Deployments.Clusters

  @migration "20261211000000_hash_existing_tokens.exs"

  describe "hash existing tokens migration" do
    test "legacy plaintext access tokens are hashed and still authenticate" do
      legacy = insert(:access_token, token: "console-#{Console.rand_alphanum(30)}")
      unicode = insert(:access_token, token: "console-ünïcødé-#{Console.rand_alphanum(10)}")
      {:ok, fresh} = Users.create_access_token(insert(:user))

      :ok = run_migration(@migration)

      for token <- [legacy, unicode] do
        stored = Console.Repo.get!(AccessToken, token.id)
        assert stored.token == TokenHash.hash(token.token)

        # every way the app resolves a presented access token
        assert %{id: user_id} = Users.get_by_token(token.token)
        assert user_id == token.user_id
        assert %{id: ^user_id} = Console.authed_user(token.token)
        assert {:ok, %{id: id}} = Users.introspect_access_token(token.token, token.user)
        assert id == token.id

        # the stored hash itself is never a usable credential
        refute Users.get_by_token(stored.token)
      end

      # rows that were already hashed are left alone, not hashed twice
      assert Console.Repo.get!(AccessToken, fresh.id).token == fresh.token
      assert Users.get_by_token(fresh.plain_token).id == fresh.user_id
    end

    test "legacy access tokens can still be deleted by token and by id after migrating" do
      user = insert(:user)
      by_token = insert(:access_token, user: user, token: "console-#{Console.rand_alphanum(30)}")
      by_id = insert(:access_token, user: user, token: "console-#{Console.rand_alphanum(30)}")

      :ok = run_migration(@migration)

      # warm the cache, deletion must evict it whichever way the token is addressed
      assert Users.get_by_token(by_token.token)
      assert Users.get_by_token(by_id.token)

      {:ok, _} = Users.delete_access_token(by_token.token, user)
      {:ok, _} = Users.delete_access_token_by_id(by_id.id, user)

      refute Users.get_by_token(by_token.token)
      refute Users.get_by_token(by_id.token)
      refute refetch(by_token)
      refute refetch(by_id)
    end

    test "legacy plaintext refresh tokens are hashed and can still be redeemed" do
      user = insert(:user)
      legacy = insert(:refresh_token, user: user, token: Console.rand_alphanum(32))

      :ok = run_migration(@migration)

      assert Console.Repo.get!(RefreshToken, legacy.id).token == TokenHash.hash(legacy.token)
      assert Users.get_refresh_token(legacy.token).id == legacy.id

      {:ok, %{id: id, refresh_token: %RefreshToken{plain_token: next}}} = Users.authorize_refresh(legacy.token)
      assert id == user.id
      assert Users.get_refresh_token(next)
    end

    test "legacy plaintext bootstrap tokens are hashed and still authenticate" do
      legacy = insert(:bootstrap_token, token: "plrl-edge-#{Console.rand_alphanum(30)}")

      :ok = run_migration(@migration)

      stored = Console.Repo.get!(BootstrapToken, legacy.id)
      assert stored.token == TokenHash.hash(legacy.token)
      assert %{id: user_id, bootstrap: %{id: bootstrap_id}} = Users.get_by_bootstrap_token(legacy.token)
      assert user_id == legacy.user_id
      assert bootstrap_id == legacy.id
      assert %{id: ^user_id} = Console.authed_user(legacy.token)
      refute Users.get_by_bootstrap_token(stored.token)
    end

    test "cluster deploy tokens, and the tokens rotated out of them, are hashed and still authenticate" do
      cluster = insert(:cluster, deploy_token: "deploy-#{Console.rand_alphanum(50)}")
      other = insert(:cluster, deploy_token: "deploy-#{Console.rand_alphanum(50)}")
      rotated = insert(:deploy_token, cluster: other, token: "deploy-#{Console.rand_alphanum(50)}")

      :ok = run_migration(@migration)

      assert Console.Repo.get!(Cluster, cluster.id).deploy_token == TokenHash.hash(cluster.deploy_token)
      assert Console.Repo.get!(DeployToken, rotated.id).token == TokenHash.hash(rotated.token)

      assert Clusters.get_by_deploy_token(cluster.deploy_token).id == cluster.id
      assert Clusters.get_by_deploy_token(rotated.token).id == other.id
      assert %Cluster{id: id} = Console.authed_user(cluster.deploy_token)
      assert id == cluster.id

      # hashes are never credentials
      refute Clusters.get_by_deploy_token(TokenHash.hash(cluster.deploy_token))
      refute Clusters.get_by_deploy_token(TokenHash.hash(rotated.token))
    end

    test "rotating a migrated cluster's deploy token keeps the old one working for the grace period" do
      bot("console")
      cluster = insert(:cluster, deploy_token: "deploy-#{Console.rand_alphanum(50)}")
      legacy = cluster.deploy_token

      :ok = run_migration(@migration)
      {:ok, rotated} = Clusters.rotate_deploy_token(Console.Repo.get!(Cluster, cluster.id))

      assert rotated.plain_deploy_token
      assert rotated.deploy_token == TokenHash.hash(rotated.plain_deploy_token)
      assert Clusters.get_by_deploy_token(rotated.plain_deploy_token).id == cluster.id
      assert Clusters.get_by_deploy_token(legacy).id == cluster.id
      assert [%DeployToken{token: old}] = Console.Repo.all(DeployToken.for_cluster(cluster.id))
      assert old == TokenHash.hash(legacy)
    end

    test "a cluster migrated from a legacy token can mint a fresh one for install" do
      bot("console")
      cluster = insert(:cluster, deploy_token: "deploy-#{Console.rand_alphanum(50)}")

      :ok = run_migration(@migration)

      stored = Console.Repo.get!(Cluster, cluster.id)
      refute stored.plain_deploy_token
      {:ok, ready} = Clusters.ensure_deploy_token(stored)

      assert ready.plain_deploy_token
      assert Clusters.get_by_deploy_token(ready.plain_deploy_token).id == cluster.id
      assert Clusters.get_by_deploy_token(cluster.deploy_token).id == cluster.id
    end

    test "it is idempotent" do
      legacy = insert(:access_token, token: "console-#{Console.rand_alphanum(30)}")
      cluster = insert(:cluster, deploy_token: "deploy-#{Console.rand_alphanum(50)}")

      :ok = run_migration(@migration)
      :ok = run_migration(@migration)

      assert Console.Repo.get!(AccessToken, legacy.id).token == TokenHash.hash(legacy.token)
      assert Users.get_by_token(legacy.token).id == legacy.user_id
      assert Console.Repo.get!(Cluster, cluster.id).deploy_token == TokenHash.hash(cluster.deploy_token)
      assert Clusters.get_by_deploy_token(cluster.deploy_token).id == cluster.id
    end
  end
end
