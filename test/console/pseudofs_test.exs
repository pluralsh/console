defmodule Console.PseudoFSTest do
  use ExUnit.Case, async: true
  alias Console.PseudoFS

  describe "root?/1" do
    test "it recognizes every spelling of the root" do
      for path <- ["", "/", "//", "/.", "./", "/a/..", "/a/b/../..", "a/./..", "/..", "/../.."],
        do: assert PseudoFS.root?(path), "expected #{inspect(path)} to be the root"
    end

    test "it doesn't flag paths beneath the root" do
      for path <- ["/a", "a", "/a/", "/a/b/..", "/./a", "/../a", "/.a", "/..a"],
        do: refute PseudoFS.root?(path), "expected #{inspect(path)} not to be the root"
    end
  end

  describe "delete/2" do
    test "it refuses the root before touching the filesystem" do
      for path <- ["/", "", "/a/.."],
        do: assert PseudoFS.delete("tenant", path) == {:error, "cannot delete the root of the workbench filesystem"}
    end
  end
end
