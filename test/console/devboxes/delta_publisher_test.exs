defmodule Console.Devboxes.DeltaPublisherTest do
  use ExUnit.Case, async: true
  alias Console.Devboxes.DeltaPublisher

  describe "#publish/3" do
    test "an instance's deltas publish in order on its own process" do
      me = self()
      id = Ecto.UUID.generate()

      :ok = DeltaPublisher.publish(id, Enum.to_list(1..20), &send(me, {:published, self(), &1}), &send(me, {:resync, &1}))
      :ok = DeltaPublisher.publish(id, Enum.to_list(21..40), &send(me, {:published, self(), &1}), &send(me, {:resync, &1}))

      [{pid, _}] = Registry.lookup(DeltaPublisher.registry(), id)
      for n <- 1..40, do: assert_receive {:published, ^pid, ^n}
    end

    test "a stuck instance doesn't hold up another" do
      me = self()
      stuck = Ecto.UUID.generate()
      other = Ecto.UUID.generate()

      :ok = DeltaPublisher.publish(stuck, [:block], fn _ ->
        send(me, {:blocked, self()})
        receive do: (:release -> :ok)
      end, fn _ -> :ok end)
      assert_receive {:blocked, stuck_pid}

      :ok = DeltaPublisher.publish(other, [:hi], &send(me, {:published, self(), &1}), &send(me, {:resync, &1}))
      assert_receive {:published, other_pid, :hi}
      refute other_pid == stuck_pid

      send(stuck_pid, :release)
    end

    @tag :capture_log
    test "a publisher's crash on one delta doesn't drop the rest" do
      me = self()
      id = Ecto.UUID.generate()

      :ok = DeltaPublisher.publish(id, [1, :boom, 2], fn
        :boom -> raise "boom"
        n -> send(me, {:published, n})
      end, fn _ -> :ok end)

      # the rescue logs a formatted stacktrace before moving on, which can take a while on a loaded ci runner
      assert_receive {:published, 1}, 5_000
      assert_receive {:published, 2}, 5_000
    end

    test "sessions whose deltas were dropped resync once, after what was queued before" do
      me = self()
      id = Ecto.UUID.generate()
      delta = fn sid, n -> %{session_id: sid, n: n} end
      publish = &send(me, {:published, &1.session_id, &1.n})
      resync = &send(me, {:resync, &1})

      :ok = DeltaPublisher.publish(id, [:block], fn _ ->
        send(me, {:blocked, self()})
        receive do: (:release -> :ok)
      end, resync)
      assert_receive {:blocked, pid}

      # fill the stuck publisher's queue, then overflow it with deltas of two sessions, twice over
      for n <- 1..2_000, do: :ok = DeltaPublisher.publish(id, [delta.("s1", n)], publish, resync)
      :ok = DeltaPublisher.publish(id, [delta.("s1", :lost), delta.("s2", :lost)], publish, resync)
      :ok = DeltaPublisher.publish(id, [delta.("s1", :lost_too)], publish, resync)

      send(pid, :release)
      assert_receive {:published, "s1", 2_000}, 5_000
      assert_receive {:resync, first}, 5_000
      assert_receive {:resync, second}
      assert Enum.sort([first, second]) == ["s1", "s2"]
      refute_receive {:resync, _}
      refute_received {:published, _, :lost}
    end
  end
end
