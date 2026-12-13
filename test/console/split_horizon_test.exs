defmodule Console.SplitHorizonTest do
  use Console.DataCase, async: false
  alias Console.WorkloadIdentity
  alias Console.Deployments.WorkbenchFiles

  setup do
    url = Console.conf(:url)
    ext = Console.conf(:ext_url)
    on_exit(fn ->
      Application.put_env(:console, :url, url)
      Application.put_env(:console, :ext_url, ext)
    end)
  end

  defp hosts(main, ext) do
    Application.put_env(:console, :url, main)
    Application.put_env(:console, :ext_url, ext)
  end

  describe "a single host console" do
    setup do: hosts("https://console.example.com", "https://console.example.com")

    test "it hands out main host urls" do
      refute Console.split_horizon?()
      id = Ecto.UUID.generate()
      assert WorkloadIdentity.issuer_url("devboxes", id) == "https://console.example.com/oidc/devboxes/#{id}"
      assert WorkbenchFiles.download_url(id, "/a.md", id, remote: true) =~ "https://console.example.com/v1/workbenches/files/download?token="
    end
  end

  describe "a split horizon console" do
    setup do: hosts("https://console.internal.example.com", "https://console.example.com")

    test "devbox workload identity issuers are on the external host" do
      assert Console.split_horizon?()
      id = Ecto.UUID.generate()
      assert WorkloadIdentity.issuer_url("devboxes", id) == "https://console.example.com/ext/oidc/devboxes/#{id}"
    end

    test "downloads for remote callers are on the external host, others on the main one" do
      id = Ecto.UUID.generate()
      assert WorkbenchFiles.download_url(id, "/a.md", id, remote: true) =~ "https://console.example.com/ext/v1/workbenches/files/download?token="
      assert WorkbenchFiles.download_url(id, "/a.md", id) =~ "https://console.internal.example.com/v1/workbenches/files/download?token="
    end
  end
end
