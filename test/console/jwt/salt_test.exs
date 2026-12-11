defmodule Console.JWT.SaltTest do
  use Console.DataCase, async: false
  alias Console.JWT.Salt

  setup do
    prior = Console.conf(:jwt_salt)
    on_exit(fn -> Application.put_env(:console, :jwt_salt, prior) end)
    :ok
  end

  describe "#compute/1" do
    test "it is sha256 over the user id and salt" do
      expected = Base.encode16(:crypto.hash(:sha256, "some-id:#{Console.conf(:jwt_salt)}"), case: :lower)
      assert Salt.compute("some-id") == expected
    end

    test "it matches the vector KAS is tested against (go/kubernetes-agent/kas/pkg/plural/api/jwt_salt_test.go)" do
      Application.put_env(:console, :jwt_salt, "salt")
      assert Salt.compute("some-id") == "3c4534a3f0f5dc02ea81274dac34c80029654418dd9f524dac1117d8d116264c"
    end

    test "it is nil without a configured salt" do
      Application.put_env(:console, :jwt_salt, nil)
      refute Salt.compute("some-id")
    end
  end

  describe "jwts" do
    test "user jwts carry the salt claim and verify" do
      user = insert(:user)
      {:ok, token, claims} = Console.Guardian.encode_and_sign(user)

      assert claims["plrl.salt"] == Salt.compute(user.id)
      {:ok, found, _} = Console.Guardian.resource_from_token(token)
      assert found.id == user.id
      assert Console.authed_user(token).id == user.id
    end

    test "jwts signed with the right secret but without the salt claim are rejected" do
      user = insert(:user)
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email})

      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
      {:error, :invalid_salt} = Console.Guardian.decode_and_verify(token)
      assert Console.authed_user(token) == :error
    end

    test "jwts with a salt claim for another user are rejected" do
      user = insert(:user)
      other = insert(:user)
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.salt" => Salt.compute(other.id)})

      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
    end

    test "jwts with a salt claim computed from the wrong salt are rejected" do
      user = insert(:user)
      wrong = Base.encode16(:crypto.hash(:sha256, "#{user.id}:guess"), case: :lower)
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.salt" => wrong})

      {:error, :invalid_salt} = Console.Guardian.resource_from_token(token)
    end

    test "a correctly salted forged token is accepted, showing the salt is the only additional secret" do
      user = insert(:user)
      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email, "plrl.salt" => Salt.compute(user.id)})

      {:ok, found, _} = Console.Guardian.resource_from_token(token)
      assert found.id == user.id
    end

    test "without a configured salt the claim is neither minted nor required" do
      Application.put_env(:console, :jwt_salt, nil)
      user = insert(:user)

      {:ok, _, claims} = Console.Guardian.encode_and_sign(user)
      refute Map.has_key?(claims, "plrl.salt")

      token = forge(%{"sub" => "user:#{user.id}", "email" => user.email})
      {:ok, found, _} = Console.Guardian.resource_from_token(token)
      assert found.id == user.id
    end

    test "jwts which aren't for users don't need the claim" do
      assert {:ok, %{"sub" => "devbox_instance:abc"}} = Salt.verify(%{"sub" => "devbox_instance:abc"})
    end
  end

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
