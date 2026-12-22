defmodule Console.Devboxes.ConsoleSignInTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes
  alias Console.Devboxes.Control
  alias Console.Schema.DevboxInstance

  defp reload(inst), do: Console.Repo.get!(DevboxInstance, inst.id)

  # an instance whose owner can use it (read access to its workbench)
  defp owned(attrs \\ []) do
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    insert(:devbox_instance, Keyword.merge([user: user, workbench: wb, status: :running], attrs))
  end

  describe "set_console_sign_in/3" do
    test "the owner can let a sign-in through, and stop it" do
      inst = owned()
      expect(Control.Test, :set_console_sign_in, fn %{id: id}, true when id == inst.id -> :ok end)

      {:ok, updated} = Devboxes.set_console_sign_in(inst.id, true, inst.user)
      assert updated.console_sign_in

      expect(Control.Test, :set_console_sign_in, fn _, false -> :ok end)
      {:ok, updated} = Devboxes.set_console_sign_in(inst.id, false, inst.user)
      refute updated.console_sign_in
    end

    test "only the owner can" do
      inst = owned()
      admin = insert(:user, roles: %{admin: true})

      {:error, "only the instance's owner" <> _} = Devboxes.set_console_sign_in(inst.id, true, admin)
      refute reload(inst).console_sign_in
    end

    test "an ended instance can't" do
      inst = owned(status: :completed)
      {:error, _} = Devboxes.set_console_sign_in(inst.id, true, inst.user)
    end

    test "turning it on is undone if the gateway refuses" do
      inst = owned()
      expect(Control.Test, :set_console_sign_in, fn _, true -> {:error, "gateway unavailable"} end)

      {:error, _} = Devboxes.set_console_sign_in(inst.id, true, inst.user)
      refute reload(inst).console_sign_in
    end

    test "blocking closes the sockets a sign-in opened from the box" do
      inst = owned(console_sign_in: true)
      Phoenix.PubSub.subscribe(Console.PubSub, Devboxes.sign_in_topic(inst.id))
      expect(Control.Test, :set_console_sign_in, fn _, false -> :ok end)

      {:ok, _} = Devboxes.set_console_sign_in(inst.id, false, inst.user)
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
    end

    test "an opted-in instance ending closes them too" do
      inst = owned(console_sign_in: true)
      other = owned(console_sign_in: false)
      Phoenix.PubSub.subscribe(Console.PubSub, Devboxes.sign_in_topic(inst.id))
      Phoenix.PubSub.subscribe(Console.PubSub, Devboxes.sign_in_topic(other.id))

      Devboxes.notify({:ok, %{inst | status: :running}}, :update)
      refute_receive %Phoenix.Socket.Broadcast{event: "disconnect"}, 50

      Devboxes.notify({:ok, %{other | status: :completed}}, :update)
      refute_receive %Phoenix.Socket.Broadcast{event: "disconnect"}, 50

      Devboxes.notify({:ok, %{inst | status: :completed}}, :update)
      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect", topic: topic}
      assert topic == Devboxes.sign_in_topic(inst.id)
    end

    test "turning it off stays off even if the gateway refuses" do
      inst = owned(console_sign_in: true)
      expect(Control.Test, :set_console_sign_in, fn _, false -> {:error, "gateway unavailable"} end)

      {:error, _} = Devboxes.set_console_sign_in(inst.id, false, inst.user)
      refute reload(inst).console_sign_in
    end
  end

  describe "console_sign_in_allowed?/2" do
    test "only the opted-in owner's sign-in, from a live instance" do
      inst = insert(:devbox_instance, status: :running, console_sign_in: true)
      off = insert(:devbox_instance, status: :running)
      ended = insert(:devbox_instance, status: :completed, console_sign_in: true)

      assert Devboxes.console_sign_in_allowed?(nil, insert(:user))
      assert Devboxes.console_sign_in_allowed?(inst.id, inst.user)
      refute Devboxes.console_sign_in_allowed?(inst.id, insert(:user))
      refute Devboxes.console_sign_in_allowed?(off.id, off.user)
      refute Devboxes.console_sign_in_allowed?(ended.id, ended.user)
      refute Devboxes.console_sign_in_allowed?("not-an-id", inst.user)
      refute Devboxes.console_sign_in_allowed?(Ecto.UUID.generate(), inst.user)
    end

    test "reads the instance from a socket's x headers" do
      assert Devboxes.sign_in_instance([{"x-forwarded-for", "1.2.3.4"}, {"X-Plural-Devbox-Instance", "i-1"}]) == "i-1"
      assert Devboxes.sign_in_instance([{"x-forwarded-for", "1.2.3.4"}]) == nil
      assert Devboxes.sign_in_instance(nil) == nil
    end
  end
end
