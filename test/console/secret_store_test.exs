defmodule Console.SecretStoreTest do
  use ExUnit.Case, async: false
  use Mimic
  alias Console.SecretStore
  alias Console.SecretStore.{AWS, GCP, Azure}
  alias GoogleApi.SecretManager.V1.Model.{AccessSecretVersionResponse, SecretPayload}

  setup :set_mimic_global

  setup do
    on_exit(fn -> SecretStore.load!(%{}) end)
    :ok
  end

  describe "#config/1" do
    test "it is disabled unless opted in" do
      refute SecretStore.config(%{})
      refute SecretStore.config(%{"SECRET_STORE_ENABLED" => "false", "SECRET_STORE_PROVIDER" => "aws", "SECRET_STORE_NAME" => "n"})
    end

    test "it resolves the provider, name and options" do
      env = %{"SECRET_STORE_ENABLED" => "true", "SECRET_STORE_PROVIDER" => "vault", "SECRET_STORE_NAME" => "secret/console", "SECRET_STORE_ROLE" => "console"}
      assert {Console.SecretStore.Vault, "secret/console", %{role: "console", region: nil}} = SecretStore.config(env)
    end

    test "it raises on bad providers or a missing name" do
      assert_raise ArgumentError, ~r/unknown SECRET_STORE_PROVIDER/, fn ->
        SecretStore.config(%{"SECRET_STORE_ENABLED" => "true", "SECRET_STORE_PROVIDER" => "ibm", "SECRET_STORE_NAME" => "n"})
      end

      assert_raise ArgumentError, ~r/SECRET_STORE_NAME/, fn ->
        SecretStore.config(%{"SECRET_STORE_ENABLED" => "true", "SECRET_STORE_PROVIDER" => "aws"})
      end
    end
  end

  describe "#load!/1 and #get/1" do
    test "the store wins over env, which is the fallback, and placeholders are unset" do
      System.put_env("SS_TEST_FALLBACK", "from-env")
      System.put_env("SS_TEST_OVERRIDE", "from-env")
      System.put_env("SS_TEST_PLACEHOLDER", SecretStore.placeholder())
      on_exit(fn -> Enum.each(~w(SS_TEST_FALLBACK SS_TEST_OVERRIDE SS_TEST_PLACEHOLDER), &System.delete_env/1) end)

      expect(ExAws, :request, fn _, [region: "us-east-2"] ->
        {:ok, %{"SecretString" => Jason.encode!(%{"SS_TEST_OVERRIDE" => "from-store", "PORT" => 5432})}}
      end)

      SecretStore.load!(%{"SECRET_STORE_ENABLED" => "true", "SECRET_STORE_PROVIDER" => "aws", "SECRET_STORE_NAME" => "console", "SECRET_STORE_REGION" => "us-east-2"})

      assert SecretStore.get("SS_TEST_OVERRIDE") == "from-store"
      assert SecretStore.get("SS_TEST_FALLBACK") == "from-env"
      assert SecretStore.get("PORT") == "5432"
      assert SecretStore.stored("SS_TEST_OVERRIDE") == "from-store"
      refute SecretStore.stored("SS_TEST_FALLBACK")
      refute SecretStore.get("SS_TEST_PLACEHOLDER")
      assert_raise ArgumentError, fn -> SecretStore.get!("SS_TEST_PLACEHOLDER") end
    end

    test "it is exactly System.get_env when not opted in" do
      SecretStore.load!(%{})
      System.put_env("SS_TEST_ENV_ONLY", "v")
      System.put_env("SS_TEST_ENV_EMPTY", "")
      on_exit(fn -> Enum.each(~w(SS_TEST_ENV_ONLY SS_TEST_ENV_EMPTY), &System.delete_env/1) end)

      assert SecretStore.get("SS_TEST_ENV_ONLY") == "v"
      assert SecretStore.get("SS_TEST_ENV_EMPTY") == ""
      refute SecretStore.get("SS_TEST_ENV_UNSET")
      refute SecretStore.stored("SS_TEST_ENV_ONLY")
    end

    test "it crashes with a clear error if the secret can't be fetched" do
      expect(ExAws, :request, fn _, _ -> {:error, {:http_error, 403, "AccessDenied"}} end)

      assert_raise RuntimeError, ~r/failed to load secrets from Console.SecretStore.AWS secret console: secrets manager read failed/, fn ->
        SecretStore.load!(%{"SECRET_STORE_ENABLED" => "true", "SECRET_STORE_PROVIDER" => "aws", "SECRET_STORE_NAME" => "console", "SECRET_STORE_REGION" => "us-east-1"})
      end
    end

    test "it crashes if the secret isn't a json object" do
      expect(ExAws, :request, fn _, _ -> {:ok, %{"SecretString" => "[1, 2]"}} end)

      assert_raise RuntimeError, ~r/must be a json object/, fn ->
        SecretStore.load!(%{"SECRET_STORE_ENABLED" => "true", "SECRET_STORE_PROVIDER" => "aws", "SECRET_STORE_NAME" => "console", "SECRET_STORE_REGION" => "us-east-1"})
      end
    end
  end

  describe "#persist_cookie/2" do
    test "it writes the cookie owner-only, replacing any previous one" do
      path = Path.join(System.tmp_dir!(), "ss-cookie-#{System.unique_integer([:positive])}")
      on_exit(fn -> File.rm(path) end)

      assert SecretStore.persist_cookie("old", path) == :ok
      assert SecretStore.persist_cookie("live-cookie", path) == :ok
      assert File.read!(path) == "live-cookie"
      assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600
      assert Path.wildcard("#{path}.*") == []
    end

    test "it returns an error rather than crashing on an unwritable path" do
      warning = ExUnit.CaptureIO.capture_io(:stderr, fn ->
        assert {:error, :enoent} = SecretStore.persist_cookie("c", "/nonexistent-dir/cookie")
      end)
      assert warning =~ "could not persist the secret store erlang cookie"
    end
  end

  describe "#share_cookie/2" do
    setup do
      path = Path.join(System.tmp_dir!(), "ss-cookie-#{System.unique_integer([:positive])}")
      on_exit(fn -> File.rm(path) end)
      {:ok, path: path}
    end

    test "it persists the cookie for remote shells by default", %{path: path} do
      assert SecretStore.share_cookie("live-cookie", %{"CONSOLE_COOKIE_FILE" => path}) == :ok
      assert File.read!(path) == "live-cookie"
    end

    test "it writes nothing, and removes a stale file, when remote shells are disabled", %{path: path} do
      File.write!(path, "stale")
      env = %{"CONSOLE_COOKIE_FILE" => path, "SECRET_STORE_REMOTE_SHELL" => "false"}

      assert SecretStore.share_cookie("live-cookie", env) == :ok
      refute File.exists?(path)
      assert SecretStore.share_cookie("live-cookie", env) == :ok
      refute File.exists?(path)
    end
  end

  describe "AWS" do
    test "it derives the region from an arn" do
      assert AWS.region("arn:aws:secretsmanager:eu-west-1:123:secret:console", %{}) == {:ok, "eu-west-1"}
    end
  end

  describe "GCP" do
    test "it reads the latest version through the metadata server identity" do
      expect(Goth.Token, :fetch, fn opts ->
        assert opts[:source] == {:metadata, []}
        {:ok, %Goth.Token{token: "tok"}}
      end)
      expect(GoogleApi.SecretManager.V1.Api.Projects, :secretmanager_projects_secrets_versions_access, fn _, "projects/p/secrets/console/versions/latest" ->
        {:ok, %AccessSecretVersionResponse{payload: %SecretPayload{data: Base.encode64(~s({"AES_KEY": "k"}))}}}
      end)

      assert GCP.fetch("console", %{project: "p"}) == {:ok, ~s({"AES_KEY": "k"})}
    end

    test "it keeps pinned versions and requires a project for bare names" do
      assert GCP.resource("projects/p/secrets/s/versions/3", %{}) == {:ok, "projects/p/secrets/s/versions/3"}
      assert {:error, _} = GCP.resource("s", %{})
    end
  end

  describe "Azure" do
    test "it reads key vault with a workload identity token" do
      expect(Console.Storage.Azure.Credentials, :exchange, fn "https://vault.azure.net/.default" -> {:ok, "tok", 3600} end)
      expect(Req, :get, fn %Req.Request{options: %{base_url: "https://v.vault.azure.net"}}, opts ->
        assert opts[:url] == "/secrets/console"
        {:ok, %Req.Response{status: 200, body: %{"value" => ~s({"AES_KEY": "k"})}}}
      end)

      assert Azure.fetch("https://v.vault.azure.net/secrets/console", %{}) == {:ok, ~s({"AES_KEY": "k"})}
    end

    test "it needs a vault url for bare names" do
      assert Azure.locate("console", %{vault_url: "https://v.vault.azure.net/"}) == {:ok, "https://v.vault.azure.net", "console"}
      assert {:error, _} = Azure.locate("console", %{})
    end
  end

  describe "Vault" do
    test "libvault unwraps a real kv v2 response into the secret's key/value map" do
      Application.put_env(:console, :secret_store_tesla_adapter, {Tesla.Mock, []})
      on_exit(fn -> Application.delete_env(:console, :secret_store_tesla_adapter) end)

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://vault/v1/auth/k8s/login", body: body} ->
          assert %{"role" => "console", "jwt" => "sa-jwt"} = Jason.decode!(body)
          Tesla.Mock.json(%{"auth" => %{"client_token" => "t", "lease_duration" => 3600}})
        %{method: :get, url: "https://vault/v1/secret/data/console", headers: headers} ->
          assert {"X-Vault-Token", "t"} in headers
          assert {"x-vault-namespace", "ns"} in headers
          Tesla.Mock.json(%{
            "data" => %{
              "data" => %{"AES_KEY" => "k", "POSTGRES_URL" => "postgres://db"},
              "metadata" => %{"version" => 3, "created_time" => "2026-12-15T00:00:00Z"}
            }
          })
      end)

      path = Path.join(System.tmp_dir!(), "ss-vault-jwt-real")
      File.write!(path, "sa-jwt")
      System.put_env("VAULT_JWT_FILE", path)
      on_exit(fn -> System.delete_env("VAULT_JWT_FILE") end)

      opts = %{address: "https://vault", role: "console", auth_path: "k8s", namespace: "ns"}
      assert Console.SecretStore.Vault.fetch("secret/console", opts) == {:ok, %{"AES_KEY" => "k", "POSTGRES_URL" => "postgres://db"}}
    end

    test "an empty secret is an error" do
      expect(Vault, :auth, fn v, _ -> {:ok, %{v | token: "t"}} end)
      expect(Vault, :read, fn _, _ -> {:ok, %{}} end)

      path = Path.join(System.tmp_dir!(), "ss-vault-jwt-empty")
      File.write!(path, "sa-jwt")
      System.put_env("VAULT_JWT_FILE", path)
      on_exit(fn -> System.delete_env("VAULT_JWT_FILE") end)

      assert Console.SecretStore.Vault.fetch("secret/console", %{address: "https://vault", role: "console"}) == {:error, "vault secret is empty"}
    end

    test "it logs in with kubernetes auth and reads kv v2" do
      path = Path.join(System.tmp_dir!(), "ss-vault-jwt")
      File.write!(path, "sa-jwt\n")
      System.put_env("VAULT_JWT_FILE", path)
      on_exit(fn -> System.delete_env("VAULT_JWT_FILE") end)

      expect(Vault, :auth, fn %Vault{auth_path: "kubernetes", host: "https://vault"} = v, %{role: "console", jwt: "sa-jwt"} -> {:ok, %{v | token: "t"}} end)
      expect(Vault, :read, fn %Vault{token: "t", engine: Vault.Engine.KVV2}, "secret/console" -> {:ok, %{"AES_KEY" => "k"}} end)

      assert Console.SecretStore.Vault.fetch("secret/console", %{address: "https://vault/", role: "console"}) == {:ok, %{"AES_KEY" => "k"}}
    end
  end
end
