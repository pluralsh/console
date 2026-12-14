defmodule Console.AI.Provider.VertexTest do
  use ExUnit.Case, async: true

  alias Console.AI.Vertex

  @source %{"file" => "/var/run/secrets/gcp/token"}
  @wif %{
    "type" => "external_account",
    "token_url" => "https://sts.googleapis.com/v1/token",
    "audience" => "//iam.googleapis.com/projects/123/locations/global/workloadIdentityPools/test/providers/oidc",
    "subject_token_type" => "urn:ietf:params:oauth:token-type:jwt",
    "credential_source" => @source,
    "universe_domain" => "googleapis.com"
  }

  test "uses direct workload identity for a projected JWT with explicit or default text format" do
    for source <- [@source, Map.put(@source, "format", %{"type" => "text"})] do
      creds = %{@wif | "credential_source" => source}
      assert {:ok, [source: {:workload_identity, ^creds}]} = Vertex.goth_options(Jason.encode!(creds))
    end
  end

  test "preserves default credentials and service account keys with or without a type" do
    assert {:ok, []} = Vertex.goth_options(nil)

    key = %{"private_key" => "test-key", "client_email" => "test@example.com"}
    for creds <- [key, Map.put(key, "type", "service_account")] do
      assert {:ok, [source: {:service_account, ^creds}]} = Vertex.goth_options(Jason.encode!(creds))
    end
    assert {:error, _} = Vertex.goth_options(Jason.encode!(Map.put(key, "type", nil)))
  end

  test "does not forward unrelated fields to the workload identity worker" do
    json = Jason.encode!(Map.put(@wif, "private_key", "sentinel-key"))
    assert Vertex.goth_options(json) == {:ok, [source: {:workload_identity, @wif}]}
  end

  test "rejects malformed or incomplete credentials before fetching a token" do
    for json <- ["{", "null", "[]", "{}", ~s({"type":"service_account"}), ~s({"type":"authorized_user"})] do
      assert {:error, "invalid or unsupported Vertex credentials"} = Vertex.completion(%Vertex{service_account_json: json}, [], [])
    end

    for key <- Map.keys(@wif) -- ["universe_domain"] do
      assert {:error, _} = Vertex.goth_options(Jason.encode!(Map.delete(@wif, key)))
    end
  end

  test "rejects arbitrary token destinations, files, mixed sources and unsupported formats" do
    for override <- [
      %{"token_url" => "https://example.com/token"},
      %{"service_account_impersonation_url" => "https://example.com/impersonate"},
      %{"service_account_impersonation_url" => nil},
      %{"audience" => "other"},
      %{"subject_token_type" => "unknown"},
      %{"credential_source" => %{"file" => "/etc/passwd"}},
      %{"credential_source" => Map.put(@source, "url", "https://example.com")},
      %{"credential_source" => Map.put(@source, "format", %{"type" => "json"})},
      %{"credential_source" => Map.put(@source, "format", nil)}
    ] do
      assert {:error, _} = Vertex.goth_options(Jason.encode!(Map.merge(@wif, override)))
    end
  end
end
