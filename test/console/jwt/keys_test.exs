defmodule Console.JWT.KeysTest do
  # the keys are cached once per node, and rotation changes what every test would be told, so these run alone
  use Console.DataCase, async: false
  use Mimic
  alias Console.JWT.Keys
  alias Console.Schema.JwtSigningKey

  setup do
    # every test starts from no keys: the one made up front for the rest of the suite goes too, until the rollback
    Repo.delete_all(JwtSigningKey)
    Keys.invalidate()
    on_exit(fn -> Keys.invalidate() end)
    {:ok, user: insert(:user)}
  end

  defp header(token), do: JOSE.JWT.peek_protected(token) |> JOSE.JWS.to_map() |> elem(1)
  defp age(key, secs) do
    at = DateTime.add(DateTime.utc_now(), -secs, :second)
    Repo.update_all(from(k in JwtSigningKey, where: k.id == ^key.id), set: [inserted_at: at, activated_at: at])
  end

  describe "signing" do
    test "jwts are signed with RS256 under the active key's kid, and verify", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      assert %{"alg" => "RS256", "kid" => kid} = header(token)

      assert [%JwtSigningKey{kid: ^kid, state: :active}] = Repo.all(JwtSigningKey)
      assert {:ok, %{"sub" => sub}} = Console.Guardian.decode_and_verify(token)
      assert sub == "user:#{user.id}"
      assert {:ok, %{id: id}, _} = Console.Guardian.resource_from_token(token)
      assert id == user.id
    end

    test "the private key is encrypted at rest, and nothing but the public key is published", %{user: user} do
      {:ok, _, _} = Console.Guardian.encode_and_sign(user)

      %{"keys" => [key]} = Keys.jwks()
      assert key["kty"] == "RSA" and key["alg"] == "RS256" and key["use"] == "sig"
      for private <- ~w(d p q dp dq qi), do: refute Map.has_key?(key, private)

      [stored] = Repo.all(JwtSigningKey)
      {:ok, %{rows: [[raw]]}} = Repo.query("SELECT private_jwk FROM jwt_signing_keys WHERE id = $1", [Ecto.UUID.dump!(stored.id)])
      refute raw =~ "\"d\""
    end

    test "a jwt naming a key the console doesn't have, or none, is refused", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      other = JOSE.JWK.generate_key({:rsa, 2048}) |> Map.update!(:fields, &Map.put(&1, "kid", "not-mine"))

      {_, forged} = JOSE.JWT.sign(other, %{"alg" => "RS256", "kid" => "not-mine"}, JOSE.JWT.peek_payload(token).fields) |> JOSE.JWS.compact()
      assert {:error, _} = Console.Guardian.decode_and_verify(forged)

      {_, nokid} = JOSE.JWT.sign(other, %{"alg" => "RS256"}, JOSE.JWT.peek_payload(token).fields) |> JOSE.JWS.compact()
      assert {:error, _} = Console.Guardian.decode_and_verify(nokid)
    end

    test "a jwt signed by a different key under a real kid is refused", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      %{"kid" => kid} = header(token)
      other = JOSE.JWK.generate_key({:rsa, 2048})

      {_, forged} = JOSE.JWT.sign(other, %{"alg" => "RS256", "kid" => kid}, JOSE.JWT.peek_payload(token).fields) |> JOSE.JWS.compact()
      assert {:error, _} = Console.Guardian.decode_and_verify(forged)
    end

    test "the public key can't be used as an hmac secret", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      %{"kid" => kid} = header(token)
      {:ok, jwk} = Keys.verifying_jwk(kid)
      {_, pem} = JOSE.JWK.to_pem(jwk)

      for alg <- ["HS256", "HS512"] do
        {_, forged} = JOSE.JWT.sign(JOSE.JWK.from_oct(pem), %{"alg" => alg, "kid" => kid}, JOSE.JWT.peek_payload(token).fields) |> JOSE.JWS.compact()
        assert {:error, _} = Console.Guardian.decode_and_verify(forged), alg
      end
    end

    test "unsigned jwts are refused", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      %{"kid" => kid} = header(token)
      claims = JOSE.JWT.peek_payload(token).fields

      for head <- [%{"alg" => "none", "typ" => "JWT"}, %{"alg" => "none", "kid" => kid}] do
        unsigned = Enum.map_join([head, claims], ".", &Base.url_encode64(Jason.encode!(&1), padding: false)) <> "."
        assert {:error, _} = Console.Guardian.decode_and_verify(unsigned)
      end
    end
  end

  describe "the legacy hmac secret" do
    setup %{user: user} do
      {:ok, _, claims} = Console.Guardian.encode_and_sign(user)
      secret = Application.get_env(:console, Console.Guardian)[:secret_key]
      {_, token} = JOSE.JWT.sign(JOSE.JWK.from_oct(secret), %{"alg" => "HS512"}, claims) |> JOSE.JWS.compact()
      on_exit(fn -> Application.put_env(:console, :jwt_legacy_hmac, true) end)
      {:ok, legacy: token}
    end

    test "still verifies what it signed, until that's turned off", %{legacy: legacy} do
      assert {:ok, _} = Console.Guardian.decode_and_verify(legacy)

      Application.put_env(:console, :jwt_legacy_hmac, false)
      assert {:error, _} = Console.Guardian.decode_and_verify(legacy)
    end

    test "is never what a new jwt is signed with", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      assert %{"alg" => "RS256"} = header(token)
    end
  end

  describe "rotate/0" do
    test "makes the first key", _ do
      assert {:ok, :created} = Keys.rotate()
      assert [%JwtSigningKey{state: :active}] = Repo.all(JwtSigningKey)
      assert {:ok, :current} = Keys.rotate()
    end

    test "publishes a new key a day ahead of a week, then promotes it a day later and retires the old", %{user: user} do
      {:ok, old_token, _} = Console.Guardian.encode_and_sign(user)
      [first] = Repo.all(JwtSigningKey)

      # six days in, the next key is published but isn't signing
      age(first, 6 * 24 * 3600 + 60)
      assert {:ok, :published} = Keys.rotate()
      assert [%{state: :active}, %{state: :pending} = pending] = JwtSigningKey.ordered() |> Repo.all()
      assert Enum.map(Keys.jwks()["keys"], & &1["kid"]) |> Enum.sort() == Enum.sort([first.kid, pending.kid])
      {:ok, still_old, _} = Console.Guardian.encode_and_sign(user)
      assert header(still_old)["kid"] == first.kid
      assert {:ok, :waiting} = Keys.rotate()

      # a day later it signs, and the old one stays published but can't sign, and has lost its private half
      age(pending, 24 * 3600 + 60)
      assert {:ok, :promoted} = Keys.rotate()
      {:ok, new_token, _} = Console.Guardian.encode_and_sign(user)
      assert header(new_token)["kid"] == pending.kid

      retired = Repo.get!(JwtSigningKey, first.id)
      assert retired.state == :retired
      assert is_nil(retired.private_jwk)
      assert retired.expires_at

      # what the old key signed still verifies, and so does what the new one does
      assert {:ok, _} = Console.Guardian.decode_and_verify(old_token)
      assert {:ok, _} = Console.Guardian.decode_and_verify(new_token)
    end

    test "deletes a retired key once the longest jwt it signed has expired", %{user: user} do
      {:ok, _, _} = Console.Guardian.encode_and_sign(user)
      [first] = Repo.all(JwtSigningKey)
      age(first, 6 * 24 * 3600 + 60)
      {:ok, :published} = Keys.rotate()
      [_, pending] = JwtSigningKey.ordered() |> Repo.all()
      age(pending, 24 * 3600 + 60)
      {:ok, :promoted} = Keys.rotate()

      Repo.update_all(from(k in JwtSigningKey, where: k.id == ^first.id), set: [expires_at: DateTime.add(DateTime.utc_now(), -1, :second)])
      {:ok, _} = Keys.rotate()

      assert [%{kid: kid}] = Repo.all(JwtSigningKey)
      assert kid == pending.kid
    end

    test "keeps the newest of several active keys, as nodes which booted together leave", _ do
      {:ok, a} = Repo.insert(JwtSigningKey.changeset(%JwtSigningKey{}, Map.merge(JwtSigningKey.generate(), %{state: :active, activated_at: DateTime.add(DateTime.utc_now(), -60, :second)})))
      {:ok, b} = Repo.insert(JwtSigningKey.changeset(%JwtSigningKey{}, Map.merge(JwtSigningKey.generate(), %{state: :active, activated_at: DateTime.utc_now()})))

      {:ok, _} = Keys.rotate()

      assert %{state: :retired} = Repo.get!(JwtSigningKey, a.id)
      assert %{state: :active} = Repo.get!(JwtSigningKey, b.id)
    end
  end

  describe "rotate_now/0" do
    test "revokes everything, so what was signed before stops verifying", %{user: user} do
      {:ok, old_token, _} = Console.Guardian.encode_and_sign(user)
      assert {:ok, _} = Console.Guardian.decode_and_verify(old_token)

      assert {:ok, %JwtSigningKey{state: :active} = fresh} = Keys.rotate_now()

      assert {:error, _} = Console.Guardian.decode_and_verify(old_token)
      assert [%{"kid" => kid}] = Keys.jwks()["keys"]
      assert kid == fresh.kid
      {:ok, new_token, _} = Console.Guardian.encode_and_sign(user)
      assert header(new_token)["kid"] == fresh.kid
      assert {:ok, _} = Console.Guardian.decode_and_verify(new_token)
    end
  end

  describe "the cache" do
    setup do
      prior = Application.get_env(:console, :jwt_keys_cache_ttl)
      on_exit(fn -> Application.put_env(:console, :jwt_keys_cache_ttl, prior) end)
      :ok
    end

    defp eventually(fun, left \\ 2_000) do
      cond do
        fun.() -> true
        left <= 0 -> false
        true ->
          Process.sleep(10)
          eventually(fun, left - 10)
      end
    end

    defp concurrently(n, fun) do
      1..n
      |> Enum.map(fn _ -> Task.async(fun) end)
      |> Task.await_many(10_000)
    end

    test "callers which find nothing cached read it once between them" do
      before = Keys.reloads()

      results = concurrently(40, fn -> Keys.signing_jwk() end)

      assert Enum.all?(results, &match?({:ok, %JOSE.JWK{}}, &1))
      assert Keys.reloads() - before == 1
    end

    test "stale keys are served at once, and read again in the background, once", %{user: user} do
      Application.put_env(:console, :jwt_keys_cache_ttl, 50)
      {:ok, _, _} = Console.Guardian.encode_and_sign(user)
      [first] = Keys.cached_kids()

      # a key published since, which only a read picks up
      {:ok, next} = Repo.insert(JwtSigningKey.changeset(%JwtSigningKey{}, Map.merge(JwtSigningKey.generate(), %{state: :pending})))
      Process.sleep(60)
      before = Keys.reloads()

      results = concurrently(40, fn -> Keys.signing_jwk() end)

      assert Enum.all?(results, &match?({:ok, %JOSE.JWK{}}, &1)), "served from what was cached"
      assert eventually(fn -> next.kid in Keys.cached_kids() end), "and read again behind them"
      assert Keys.reloads() - before == 1
      assert first in Keys.cached_kids()
    end

    test "a read which changes nothing leaves the cache as it was", %{user: user} do
      {:ok, _, _} = Console.Guardian.encode_and_sign(user)
      cached = :persistent_term.get({Keys, :keys})

      Application.put_env(:console, :jwt_keys_cache_ttl, 1)
      Process.sleep(5)
      before = Keys.reloads()
      {:ok, _} = Keys.signing_jwk()
      assert eventually(fn -> Keys.reloads() > before end)

      assert :erts_debug.same(cached, :persistent_term.get({Keys, :keys})), "not written again, which is a global gc"
    end
  end

  describe "when the keys can't be read" do
    setup :set_mimic_global

    setup do
      prior = Application.get_env(:console, :jwt_keys_cache_ttl)
      on_exit(fn -> Application.put_env(:console, :jwt_keys_cache_ttl, prior) end)
      :ok
    end

    @tag :capture_log
    test "the node keeps signing and verifying with the keys it has", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)

      Application.put_env(:console, :jwt_keys_cache_ttl, 1)
      stub(Keys.Store, :published_with_active, fn -> raise DBConnection.ConnectionError, "the database is down" end)
      Process.sleep(5)
      before = Keys.reloads()

      assert {:ok, _} = Console.Guardian.decode_and_verify(token)
      assert {:ok, again, _} = Console.Guardian.encode_and_sign(user)
      assert {:ok, _} = Console.Guardian.decode_and_verify(again)

      # it did try, and failing kept what it had, without trying on every request
      Process.sleep(50)
      assert Keys.reloads() - before == 1
      for _ <- 1..20, do: assert({:ok, _} = Keys.signing_jwk())
      assert Keys.reloads() - before == 1
    end

    test "a jwt naming a key the node doesn't have is refused, not an error", %{user: user} do
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      stub(Keys.Store, :published_with_active, fn -> raise DBConnection.ConnectionError, "the database is down" end)
      Process.sleep(10)

      assert {:error, :unknown_kid} = Keys.verifying_jwk("never-published")
      assert {:ok, _} = Console.Guardian.decode_and_verify(token)
    end

    @tag :capture_log
    test "with nothing read yet, signing fails rather than crashing" do
      Keys.invalidate()
      stub(Keys.Store, :published_with_active, fn -> raise DBConnection.ConnectionError, "the database is down" end)

      assert {:error, :no_signing_key} = Keys.signing_jwk()
      assert {:error, _} = Console.Guardian.encode_and_sign(insert(:user))
    end
  end
end
