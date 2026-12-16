defmodule Console.Deployments.Git.CmdTest do
  use ExUnit.Case, async: true
  alias Console.Schema.GitRepository
  alias Console.Deployments.Git.Cmd

  describe "askpass" do
    test "it answers the username prompt with GIT_USERNAME and the password prompt with the token" do
      env = [{"GIT_USERNAME", "jdoe"}, {"GIT_ACCESS_TOKEN", "BBDC-tok+en/x="}]

      assert askpass("Username for 'https://bitbucket.example.com': ", env) == "jdoe\n"
      assert askpass("Password for 'https://jdoe@bitbucket.example.com': ", env) == "BBDC-tok+en/x=\n"
    end

    test "without GIT_USERNAME it answers the token to both, as before" do
      env = [{"GIT_ACCESS_TOKEN", "tok"}]

      assert askpass("Username for 'https://github.com': ", env) == "tok\n"
      assert askpass("Password for 'https://github.com': ", env) == "tok\n"
    end
  end

  describe "#clone/1" do
    test "it only ever authenticates with the configured username, even when git re-prompts for it after a 401" do
      {port, server} = basic_auth_server(self())
      {:ok, dir} = Briefly.create(directory: true)

      git = %GitRepository{
        url: "http://127.0.0.1:#{port}/scm/proj/repo.git",
        auth_method: :basic,
        username: "jdoe",
        password: "BBDC-tok+en/x=",
        dir: dir
      }

      {:error, _} = Cmd.clone(git)
      send(server, :stop)

      creds = received_credentials()
      assert "jdoe:BBDC-tok+en/x=" in creds
      for cred <- creds, do: assert String.starts_with?(cred, "jdoe:")
    end
  end

  defp askpass(prompt, env) do
    {out, 0} = System.cmd(Console.conf(:git_askpass), [prompt], env: env)
    out
  end

  defp received_credentials(acc \\ []) do
    receive do
      {:auth, cred} -> received_credentials([cred | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # a minimal http server that 401s every request (like bitbucket datacenter given bad credentials), reporting each
  # basic auth credential it's sent to the test process
  defp basic_auth_server(parent) do
    {:ok, sock} = :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(sock)
    pid = spawn_link(fn -> accept(sock, parent) end)
    :ok = :gen_tcp.controlling_process(sock, pid)
    {port, pid}
  end

  defp accept(sock, parent) do
    receive do
      :stop -> :gen_tcp.close(sock)
    after
      0 ->
        case :gen_tcp.accept(sock, 100) do
          {:ok, conn} ->
            handle(conn, parent, "")
            accept(sock, parent)
          {:error, :timeout} -> accept(sock, parent)
        end
    end
  end

  defp handle(conn, parent, buf) do
    case String.split(buf, "\r\n\r\n", parts: 2) do
      [headers, _] ->
        with [_, b64] <- Regex.run(~r/^authorization: basic (\S+)\r?$/im, headers),
             {:ok, cred} <- Base.decode64(b64),
          do: send(parent, {:auth, cred})

        :gen_tcp.send(conn, "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"Atlassian Bitbucket\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        :gen_tcp.close(conn)
      _ ->
        case :gen_tcp.recv(conn, 0, 5_000) do
          {:ok, data} -> handle(conn, parent, buf <> data)
          _ -> :gen_tcp.close(conn)
        end
    end
  end
end
