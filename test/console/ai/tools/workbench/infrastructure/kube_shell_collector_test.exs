defmodule Console.AI.Tools.KubeShellCollectorTest do
  use ExUnit.Case, async: true
  alias Console.AI.Tools.KubeShellCollector

  describe "on_output" do
    test "it streams each chunk to the callback as it arrives, and still collects the output" do
      me = self()
      {:ok, pid} = KubeShellCollector.start(callback_pid: me, on_output: &send(me, {:chunk, &1, &2}))

      send(pid, {:stdo, "hello "})
      send(pid, {:stdo, "world"})

      assert_receive {:chunk, "hello ", 0}
      assert_receive {:chunk, "world", 1}
      assert KubeShellCollector.output(pid) == "hello world"
    end

    test "a failing callback doesn't lose the output" do
      {:ok, pid} = KubeShellCollector.start(callback_pid: self(), on_output: fn _, _ -> raise "boom" end)

      send(pid, {:stdo, "still here"})

      assert KubeShellCollector.output(pid) == "still here"
    end
  end
end
