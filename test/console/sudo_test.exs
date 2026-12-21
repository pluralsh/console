defmodule Console.SudoTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Sudo
  alias Console.Services.OAuth

  setup do
    login = Application.get_env(:console, :plural_login)
    providers = Application.get_env(:console, :oidc_providers)
    Application.put_env(:console, :plural_login, true)
    Application.put_env(:console, :oidc_providers, [plural: [client_id: "client-id", client_secret: "secret"]])
    on_exit(fn ->
      Application.put_env(:console, :plural_login, login)
      Application.put_env(:console, :oidc_providers, providers)
    end)

    # the test cache stores nothing, sudo logins need their state to survive until the callback
    stub(Console.TestCache, :put, fn k, v, _ -> Process.put({:cache, k}, v); :ok end)
    stub(Console.TestCache, :get, fn k -> Process.get({:cache, k}) end)
    stub(Console.TestCache, :delete, fn k -> Process.delete({:cache, k}); :ok end)
    :ok
  end

  defp start(user) do
    expect(OAuth, :redirect_uri, fn "https://console.example.com/sudo", %{state: state, nonce: nonce, url_extension: ext} ->
      assert {"prompt", "login"} in ext
      assert {"max_age", "0"} in ext
      "https://idp.example.com/authorize?state=#{state}&nonce=#{nonce}"
    end)

    {:ok, url} = Sudo.login_url(user, "https://console.example.com/sudo")
    %{"state" => state, "nonce" => nonce} = URI.parse(url).query |> URI.decode_query()
    {state, nonce}
  end

  defp claims(user, extra \\ %{}) do
    Map.merge(%{"email" => user.email, "auth_time" => System.system_time(:second)}, extra)
  end

  describe "#callback/2" do
    test "a fresh login of the same user gets a sudo token" do
      user = insert(:user)
      {state, nonce} = start(user)
      expect(OAuth, :retrieve_claims, fn %{code: "code", state: ^state, nonce: ^nonce} -> {:ok, claims(user)} end)

      {:ok, %{token: token, expires_at: exp}} = Sudo.callback(user, %{code: "code", state: state})

      assert Sudo.verify(token, user)
      refute Sudo.verify(token, insert(:user))
      assert DateTime.diff(exp, DateTime.utc_now()) <= 600

      # it's never a login of its own
      {:error, _} = Console.Guardian.resource_from_token(token)
    end

    test "the state can only be used once, and only by the user who started it" do
      user = insert(:user)
      {state, _} = start(user)

      {:error, _} = Sudo.callback(insert(:user), %{code: "code", state: state})

      {state, _} = start(user)
      expect(OAuth, :retrieve_claims, fn _ -> {:ok, claims(user)} end)
      {:ok, _} = Sudo.callback(user, %{code: "code", state: state})
      {:error, _} = Sudo.callback(user, %{code: "code", state: state})
    end

    test "logging in as someone else fails" do
      user = insert(:user)
      {state, _} = start(user)
      expect(OAuth, :retrieve_claims, fn _ -> {:ok, claims(user, %{"email" => "other@example.com"})} end)

      {:error, _} = Sudo.callback(user, %{code: "code", state: state})
    end

    test "a stale or unreported login fails" do
      user = insert(:user)
      {state, _} = start(user)
      expect(OAuth, :retrieve_claims, fn _ -> {:ok, claims(user, %{"auth_time" => System.system_time(:second) - 3600})} end)
      {:error, _} = Sudo.callback(user, %{code: "code", state: state})

      {state, _} = start(user)
      expect(OAuth, :retrieve_claims, fn _ -> {:ok, Map.delete(claims(user), "auth_time")} end)
      {:error, _} = Sudo.callback(user, %{code: "code", state: state})
    end

    test "service accounts can't use sudo mode" do
      {:error, _} = Sudo.login_url(insert(:user, service_account: true), nil)
    end
  end

  describe "#verify/2" do
    test "a normal jwt isn't a sudo token" do
      user = insert(:user)
      {:ok, token, _} = Console.Guardian.encode_and_sign(user)
      refute Sudo.verify(token, user)
    end
  end
end
