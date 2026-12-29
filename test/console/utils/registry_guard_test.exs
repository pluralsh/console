defmodule Console.Utils.RegistryGuardTest do
  use ExUnit.Case, async: false
  alias Console.OCI
  alias Console.Helm
  alias Console.Schema.HelmRepository
  alias Console.Utils.RegistryGuard

  setup do
    on_exit(fn -> Application.delete_env(:console, :private_registries) end)
  end

  describe "#check/1" do
    test "metadata and loopback addresses are refused, private and public ones aren't" do
      for host <- ~w(169.254.169.254 [fd00:ec2::254] [::ffff:169.254.169.254] 0.0.0.0 127.0.0.1 127.1 localhost),
        do: assert {:error, _} = RegistryGuard.check(host)

      for host <- ~w(8.8.8.8 10.0.0.1 does-not-exist.invalid),
        do: assert RegistryGuard.check(host) == :ok
    end

    test "only listed hosts can be internal once there's a list" do
      Application.put_env(:console, :private_registries, "10.0.0.1, localhost,.0.0.3,169.254.169.254")

      for host <- ~w(8.8.8.8 10.0.0.1 localhost 10.0.0.3),
        do: assert RegistryGuard.check(host) == :ok

      for host <- ~w(10.0.0.2 127.0.0.1 169.254.169.254),
        do: assert {:error, _} = RegistryGuard.check(host)
    end
  end

  describe "helm repositories" do
    test "it won't fetch an index from a metadata address" do
      client = helm("http://169.254.169.254/latest", fn _ -> flunk("requested") end)

      assert {:error, _} = Helm.Client.index(client)
    end

    test "it won't download a chart from one" do
      client = helm("http://8.8.8.8", fn _ -> flunk("requested") end)

      assert {:error, %ArgumentError{}} = Helm.Client.download(client, "http://169.254.169.254/latest", [])
      assert {:error, %ArgumentError{}} = Helm.Client.download(client, "https://169.254.169.254/latest", [])
    end

    test "it won't follow a redirect to one" do
      client = helm("http://8.8.8.8", fn
        %{host: "8.8.8.8"} = conn -> redirect(conn, "http://169.254.169.254/latest/meta-data")
        _ -> flunk("followed")
      end)

      assert {:error, _} = Helm.Client.index(client)
      assert {:error, %ArgumentError{}} = Helm.Client.download(client, "/chart.tgz", [])
    end

    test "errors don't have the response in them" do
      client = helm("http://8.8.8.8", &Plug.Conn.send_resp(&1, 403, "internal details"))

      {:error, err} = Helm.Client.download(client, "/chart.tgz", [])
      assert err =~ "status=403"
      refute err =~ "internal"
    end
  end

  describe "oci repositories" do
    test "it won't call a metadata address or follow a redirect to one" do
      assert {:error, err} = oci("oci://169.254.169.254/repo", fn _ -> flunk("requested") end) |> OCI.Client.tags()
      assert err =~ "not an allowed registry host"

      client = oci("oci://8.8.8.8/repo", fn
        %{host: "8.8.8.8"} = conn -> redirect(conn, "http://169.254.169.254/latest/meta-data")
        _ -> flunk("followed")
      end)
      assert {:error, _} = OCI.Client.tags(client)
      assert {:error, _} = OCI.Client.download_blob(client, "sha256:abc", [])
    end

    test "it won't authenticate against one" do
      client = oci("oci://8.8.8.8/repo", fn conn ->
        conn
        |> Plug.Conn.put_resp_header("www-authenticate", ~s(Bearer realm="http://169.254.169.254/latest",service="svc"))
        |> Plug.Conn.send_resp(401, "")
      end)

      assert {:error, err} = OCI.Client.tags(client)
      assert err =~ "not an allowed registry host"
    end

    test "errors only have the codes of the oci spec in them" do
      client = oci("oci://8.8.8.8/repo", fn conn ->
        conn
        |> Plug.Conn.put_status(404)
        |> Req.Test.json(%{errors: [%{code: "NAME_UNKNOWN", message: "internal"}, %{code: "internal"}], other: "internal"})
      end)

      assert OCI.Client.tags(client) == {:error, "OCI error status=404: NAME_UNKNOWN"}
    end
  end

  defp helm(url, plug) do
    client = Helm.Client.client(%HelmRepository{url: url})
    %{client | client: Req.merge(client.client, plug: plug, retry: false)}
  end

  defp oci(url, plug) do
    client = OCI.Client.new(url)
    %{client | client: Req.merge(client.client, plug: plug)}
  end

  defp redirect(conn, url) do
    conn
    |> Plug.Conn.put_resp_header("location", url)
    |> Plug.Conn.send_resp(302, "")
  end
end
