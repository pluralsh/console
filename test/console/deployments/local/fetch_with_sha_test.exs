defmodule Console.Deployments.Local.FetchWithShaTest do
  use ExUnit.Case, async: false
  alias Console.Deployments.Local.Server

  defp reader(content, sha) do
    fn ->
      path = Briefly.create!()
      File.write!(path, content)
      {:ok, f} = Server.open(path)
      {:ok, f, sha}
    end
  end

  defp unused(), do: fn -> flunk("should have been cached") end
  defp digest(), do: Console.sha(Ecto.UUID.generate())

  test "it stores content under its own digest, not the one asked for" do
    {asked, sha, victim} = {digest(), digest(), digest()}

    {:ok, _, ^sha} = Server.fetch_with_sha(asked, reader("attacker", sha))
    {:ok, _, ^sha} = Server.fetch_with_sha(sha, unused())
    {:ok, file, ^victim} = Server.fetch_with_sha(asked, reader("victim", victim))

    assert File.read!(file.path || file.file) == "victim"
  end
end
