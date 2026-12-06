defmodule Console.Devboxes.DeltaPublisherTest do
  use ExUnit.Case, async: true
  alias Console.Devboxes.DeltaPublisher

  describe "#publish/3" do
    test "an instance's deltas publish in order on its own process" do
      me = self()
      id = Ecto.UUID.generate()

      :ok = DeltaPublisher.publish(id, Enum.to_list(1..20), &send(me, {:published, self(), &1}))
      :ok = DeltaPublisher.publish(id, Enum.to_list(21..40), &send(me, {:published, self(), &1}))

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
      end)
      assert_receive {:blocked, stuck_pid}

      :ok = DeltaPublisher.publish(other, [:hi], &send(me, {:published, self(), &1}))
      assert_receive {:published, other_pid, :hi}
      refute other_pid == stuck_pid

      send(stuck_pid, :release)
    end

    test "a publisher's crash on one delta doesn't drop the rest" do
      me = self()
      id = Ecto.UUID.generate()

      :ok = DeltaPublisher.publish(id, [1, :boom, 2], fn
        :boom -> raise "boom"
        n -> send(me, {:published, n})
      end)

      assert_receive {:published, 1}
      assert_receive {:published, 2}
    end
  end
end
