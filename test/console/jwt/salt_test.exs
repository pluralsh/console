defmodule Console.JWT.SaltTest do
  use Console.DataCase, async: false
  alias Console.JWT.Salt
  alias Console.Schema.JwtSalt

  @cache_key {Console.JWT.Salt, :salt}

  describe "#salt/0" do
    setup do
      prior = :persistent_term.get(@cache_key, nil)
      :persistent_term.erase(@cache_key)
      on_exit(fn -> :persistent_term.put(@cache_key, prior) end)
      :ok
    end

    test "it generates a high entropy salt once, stores it encrypted, and caches it" do
      Console.Repo.delete_all(JwtSalt)

      salt = Salt.salt()

      assert byte_size(salt) == 128
      assert %JwtSalt{salt: ^salt} = Console.Repo.one!(JwtSalt.by_name())
      %{rows: [[raw]]} = Console.Repo.query!("SELECT salt FROM jwt_salts WHERE name = 'default'")
      refute raw == salt
      refute raw =~ salt

      # cached, so it's not reread or regenerated
      Console.Repo.delete_all(JwtSalt)
      assert Salt.salt() == salt
    end

    test "it reuses the salt another node already stored, rather than replacing it" do
      %JwtSalt{salt: existing} = Console.Repo.one!(JwtSalt.by_name())

      assert Salt.salt() == existing
      assert Console.Repo.aggregate(JwtSalt, :count) == 1
    end
  end

  describe "#compute/3" do
    test "it is sha256 over the user id, timestamp and salt" do
      expected = Base.encode16(:crypto.hash(:sha256, "some-id:1700000000:#{Salt.salt()}"), case: :lower)
      assert Salt.compute("some-id", 1_700_000_000) == expected
    end

    test "it matches the vector KAS is tested against (go/kubernetes-agent/kas/pkg/plural/api/jwt_salt_test.go)" do
      assert Salt.compute("some-id", 1_700_000_000, "salt") == "f7bf3f7b098c2dfa9ec18ab8b1955ae83274419b5ab8a0cf080dfd211ff17882"
    end
  end

  describe "jwts" do
    test "user jwts carry a timestamp and the salt claim for it, and verify" do
      user = insert(:user)
      {:ok, token, claims} = Console.Guardian.encode_and_sign(user)

      assert_in_delta claims["plrl.ts"], System.system_time(:second), 5
      assert claims["plrl.salt"] == Salt.compute(user.id, claims["plrl.ts"])
      {:ok, found, _} = Console.Guardian.resource_from_token(token)
      assert found.id == user.id
      assert Console.authed_user(token).id == user.id
    end

    test "a caller can't pick the timestamp" do
      user = insert(:user)
      {:ok, _, claims} = Console.Guardian.encode_and_sign(user, %{"plrl.ts" => 1, "plrl.salt" => "nope"})

      assert_in_delta claims["plrl.ts"], now(), 5
      assert claims["plrl.salt"] == Salt.compute(user.id, claims["plrl.ts"])
    end

    test "jwts signed with the right secret but without the salt claims are rejected" do
      user = insert(:user)
      ts = now()

      for claims <- [%{}, %{"plrl.ts" => ts}, %{"plrl.salt" => Salt.compute(user.id, ts)}] do
        token = forge(Map.merge(%{"sub" => "user:#{user.id}", "email" => user.email}, claims))

        {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
        {:error, :invalid_salt} = Console.Guardian.decode_and_verify(token)
        assert Console.authed_user(token) == :error
      end
    end

    test "jwts with a salt claim for another user are rejected" do
      user = insert(:user)
      other = insert(:user)
      ts = now()
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.ts" => ts, "plrl.salt" => Salt.compute(other.id, ts)})

      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
    end

    test "jwts with a salt claim computed from the wrong salt are rejected" do
      user = insert(:user)
      ts = now()
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.ts" => ts, "plrl.salt" => Salt.compute(user.id, ts, "guess")})

      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
    end

    test "claims lifted from a leaked jwt can't be rebound to another timestamp" do
      user = insert(:user)
      {:ok, _, %{"plrl.ts" => ts, "plrl.salt" => salt}} = Console.Guardian.encode_and_sign(user)
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.ts" => ts + 3600, "plrl.salt" => salt})

      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
    end

    test "claims lifted from a leaked jwt can't outlive it" do
      user = insert(:user)
      {:ok, _, %{"plrl.ts" => ts, "plrl.salt" => salt}} = Console.Guardian.encode_and_sign(user)
      lifted = %{"sub" => "user:#{user.id}", "email" => user.email, "plrl.ts" => ts, "plrl.salt" => salt}

      # within the original's possible lifetime it's as good as the leaked jwt itself
      {:ok, _, _} = Console.Guardian.resource_from_token(forge(lifted))

      # but a forger can't extend it past the longest lifetime console mints
      token = forge(Map.put(lifted, "exp", ts + Salt.max_age() + 3600))
      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
    end

    test "stale or future timestamps are rejected even with a matching salt claim" do
      user = insert(:user)

      for ts <- [now() - Salt.max_age() - 3600, now() + 3600] do
        claims = %{"sub" => "user:#{user.id}", "email" => user.email, "plrl.ts" => ts, "plrl.salt" => Salt.compute(user.id, ts)}

        assert Salt.verify(Map.put(claims, "exp", now() + 600)) == {:error, :invalid_salt}
      end
    end

    test "a correctly salted forged token is accepted, showing the salt is the only additional secret" do
      user = insert(:user)
      ts = now()
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.ts" => ts, "plrl.salt" => Salt.compute(user.id, ts)})

      {:ok, found, _} = Console.Guardian.resource_from_token(token)
      assert found.id == user.id
    end

    test "jwts which aren't for users don't need the claim" do
      assert {:ok, %{"sub" => "devbox_instance:abc"}} = Salt.verify(%{"sub" => "devbox_instance:abc"})
    end
  end

  defp now(), do: System.system_time(:second)

  # signs claims with the real guardian secret, bypassing `build_claims`, the way a leaked secret would be abused
  defp forge(claims) do
    now = System.system_time(:second)
    claims = Map.merge(%{"iss" => "console", "aud" => "console", "iat" => now, "exp" => now + 600, "typ" => "access"}, claims)
    secret = Application.get_env(:console, Console.Guardian)[:secret_key]
    jwk = JOSE.JWK.from_oct(secret)
    {_, token} = JOSE.JWT.sign(jwk, %{"alg" => "HS512"}, claims) |> JOSE.JWS.compact()
    token
  end
end
