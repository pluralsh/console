defmodule Console.PubSub.SiemTest do
  use Console.DataCase, async: true
  alias Console.PubSub
  alias Console.PubSub.Siemable
  alias Console.Siem.Event

  describe "Siemable" do
    test "write events with an actor become api events" do
      user = insert(:user)
      svc = insert(:service)

      assert %Event{category: :api, type: :service, action: :update, actor: %{id: id}, item: %{id: item}} =
        Siemable.siem(%PubSub.ServiceUpdated{item: svc, actor: user})

      assert id == user.id
      assert item == svc.id
    end

    test "multi word resources and actions are derived from the event name" do
      user = insert(:user)
      cron = %{id: Ecto.UUID.generate(), name: "nightly"}

      assert %Event{type: :workbench_cron, action: :delete, item: %{name: "nightly"}} =
        Siemable.siem(%PubSub.WorkbenchCronDeleted{item: cron, actor: user})
    end

    test "internal and actorless events are skipped" do
      svc = insert(:service)
      internal = insert(:user, email: "console@plural.sh")

      assert Siemable.siem(%PubSub.ServiceUpdated{item: svc, actor: internal}) == :ok
      assert Siemable.siem(%PubSub.ServiceUpdated{item: svc}) == :ok
    end

    test "unrelated events aren't selected by the consumer" do
      refute Console.PubSub.Consumer.implemented(Siemable, Module.concat(Siemable, Any), %PubSub.BuildSucceeded{})
    end

    test "user creation is attributed to the user" do
      user = insert(:user)
      assert %Event{type: :user, action: :create, actor: %{id: id}} = Siemable.siem(%PubSub.UserCreated{item: user})
      assert id == user.id
    end
  end
end
