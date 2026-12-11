defmodule Console.Schema.TokenHashTest do
  use Console.DataCase, async: true
  alias Console.Schema.{TokenHash, AccessToken}

  describe "#hash/1" do
    test "it matches the sql used to backfill existing tokens" do
      for token <- ["console-#{Console.rand_alphanum(30)}", Console.rand_alphanum(32), "deploy-ünïcode"] do
        %{rows: [[sql_hash]]} = Console.Repo.query!(
          "SELECT 'sha256:' || encode(sha256(convert_to($1, 'UTF8')), 'hex')",
          [token]
        )

        assert sql_hash == TokenHash.hash(token)
      end
    end
  end

  describe "#digest/1" do
    test "it is idempotent" do
      hashed = TokenHash.hash("console-abc")

      assert TokenHash.digest("console-abc") == hashed
      assert TokenHash.digest(hashed) == hashed
    end
  end

  describe "#cache_key/1" do
    test "a presented hash never shares the cache key of its plaintext" do
      hashed = TokenHash.hash("console-abc")

      refute TokenHash.cache_key(hashed) == TokenHash.cache_key("console-abc")
      assert TokenHash.stored_cache_key(hashed) == TokenHash.cache_key("console-abc")
      assert TokenHash.stored_cache_key("console-abc") == TokenHash.cache_key("console-abc")
    end
  end

  describe "#candidates/1" do
    test "a stored hash is never accepted as a presented token" do
      assert TokenHash.candidates(TokenHash.hash("console-abc")) == []
      assert TokenHash.candidates("console-abc") == ["console-abc", TokenHash.hash("console-abc")]
      assert TokenHash.candidates(nil) == []
    end
  end

  describe "#by_token/2" do
    test "it finds both hashed and legacy rows by their plaintext" do
      user = insert(:user)
      {:ok, fresh} = Console.Services.Users.create_access_token(user)
      legacy = insert(:access_token, token: "console-legacy-#{Console.rand_alphanum(20)}", user: user)

      assert Console.Repo.one(AccessToken.by_token(fresh.plain_token)).id == fresh.id
      assert Console.Repo.one(AccessToken.by_token(legacy.token)).id == legacy.id
    end

    test "it never matches on the stored hash" do
      {:ok, fresh} = Console.Services.Users.create_access_token(insert(:user))

      refute Console.Repo.one(AccessToken.by_token(fresh.token))
    end
  end

  describe "#put_token/4" do
    test "it stores only the hash and exposes the plaintext once" do
      {:ok, token} = Console.Services.Users.create_access_token(insert(:user))

      assert token.plain_token
      assert token.token == TokenHash.hash(token.plain_token)
      assert Console.Repo.get!(AccessToken, token.id).token == token.token
      refute Console.Repo.get!(AccessToken, token.id).plain_token
    end
  end
end
