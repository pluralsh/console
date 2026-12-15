defmodule Console.AI.GothManagerTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog

  alias Console.AI.GothManager

  @moduletag :tmp_dir
  @moduletag :capture_log

  setup %{tmp_dir: dir} do
    manager = Process.whereis(GothManager)
    on_exit(fn ->
      if pid = :sys.get_state(manager).process, do: Process.exit(pid, :kill)
    end)
    {:ok, manager: manager, path: Path.join(dir, "token")}
  end

  test "exchanges and caches the projected token, then reads it again on refresh", %{path: path, manager: manager} do
    File.write!(path, "first")
    creds = credentials(path)
    assert {:ok, %{token: "access-first"}} = GothManager.fetch(creds)
    worker = :sys.get_state(manager).process
    File.write!(path, "second")
    assert {:ok, %{token: "access-first"}} = GothManager.fetch(creds)
    send(worker, :refresh)
    :sys.get_state(worker)
    assert {:ok, %{token: "access-second"}} = GothManager.fetch(creds)
  end

  test "credential changes never return a previous worker's token", %{path: path} do
    File.write!(path, "one")
    File.write!(path <> "-other", "two")
    for _ <- 1..3 do
      assert {:ok, %{token: "access-one"}} = GothManager.fetch(credentials(path))
      assert {:ok, %{token: "access-two"}} = GothManager.fetch(credentials(path <> "-other"))
    end
  end

  test "replaces a cached worker after it dies", %{path: path, manager: manager} do
    File.write!(path, "first")
    creds = credentials(path)
    assert {:ok, %{token: "access-first"}} = GothManager.fetch(creds)
    worker = :sys.get_state(manager).process
    ref = Process.monitor(worker)
    Process.exit(worker, :kill)
    assert_receive {:DOWN, ^ref, :process, ^worker, :killed}
    File.write!(path, "second")
    assert {:ok, %{token: "access-second"}} = GothManager.fetch(creds)
    assert Process.whereis(GothManager) == manager
  end

  test "a service account key still signs a token request" do
    private = :public_key.generate_key({:rsa, 2048, 65537})
    pem = :public_key.pem_encode([:public_key.pem_entry_encode(:PrivateKeyInfo, private)])
    key = %{"private_key" => pem, "client_email" => "test@example.com"}
    exchange = fn opts ->
      %{"assertion" => jwt} = URI.decode_query(opts[:body])
      %JOSE.JWT{fields: %{"iss" => "test@example.com"}} = JOSE.JWT.peek_payload(jwt)
      {:ok, %{status: 200, body: %{"access_token" => "service-account", "expires_in" => 3600}}}
    end
    assert {:ok, %{token: "service-account"}} = GothManager.fetch(source: {:service_account, key}, http_client: exchange)
  end

  test "rejects a malformed key without exposing it in a worker crash report" do
    key = %{"private_key" => "sentinel-key", "client_email" => "test@example.com"}
    logs = capture_log(fn ->
      assert {:error, "could not fetch Google access token"} = GothManager.fetch(source: {:service_account, key})
    end)
    refute logs =~ "sentinel-key"
  end

  test "survives start failures and repeated worker crashes, then recovers", %{path: path, manager: manager} do
    creds = credentials(path)
    assert {:error, _} = GothManager.fetch(Keyword.put(creds, :http_client, :invalid))
    for _ <- 1..4, do: assert {:error, _} = GothManager.fetch(creds)
    assert Process.whereis(GothManager) == manager
    File.write!(path, "valid")
    assert {:ok, %{token: "access-valid"}} = GothManager.fetch(creds)
  end

  test "stops failed exchanges before Goth can log the response on background retries", %{path: path, manager: manager} do
    File.write!(path, "valid")
    reject = fn _ -> {:ok, %{status: 403, body: "sensitive response"}} end
    logs = capture_log(fn ->
      assert {:error, "could not fetch Google access token"} = GothManager.fetch(credentials(path, reject))
      assert is_nil(:sys.get_state(manager).process)
    end)
    refute logs =~ "sensitive response"
    assert Process.whereis(GothManager) == manager
    assert {:ok, %{token: "access-valid"}} = GothManager.fetch(credentials(path))
  end

  test "call exits cannot expose credentials to the retry logger", %{manager: manager} do
    caller = self()
    logs = capture_log(fn ->
      # Calling from inside the manager forces GenServer.call to exit with its request.
      :sys.replace_state(manager, fn state ->
        send(caller, GothManager.fetch(source: {:service_account, %{"private_key" => "sentinel-key"}}))
        state
      end)
    end)
    assert_received {:error, "could not fetch Google access token"}
    refute logs =~ "sentinel-key"
  end

  defp credentials(path, http_client \\ &exchange/1) do
    creds = %{
      "token_url" => "https://sts.googleapis.com/v1/token",
      "audience" => "//iam.googleapis.com/projects/123/locations/global/workloadIdentityPools/test/providers/oidc",
      "subject_token_type" => "urn:ietf:params:oauth:token-type:jwt",
      "credential_source" => %{"file" => path, "format" => %{"type" => "text"}}
    }
    [source: {:workload_identity, creds}, http_client: http_client]
  end

  defp exchange(opts) do
    %{"subject_token" => token} = URI.decode_query(opts[:body])
    body = Jason.encode!(%{access_token: "access-#{token}", token_type: "Bearer", expires_in: 3600})
    {:ok, %{status: 200, body: body}}
  end
end
