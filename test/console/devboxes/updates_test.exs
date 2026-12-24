defmodule Console.Devboxes.UpdatesTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes.{Control, Updates}
  alias Console.Schema.DevboxInstance

  describe "DevboxInstance.outdated?/1" do
    test "an instance is outdated when its revision isn't the one its box serves" do
      devbox = insert(:devbox, revision: 3)

      assert DevboxInstance.outdated?(insert(:devbox_instance, devbox: devbox, template_revision: "2"))
      refute DevboxInstance.outdated?(insert(:devbox_instance, devbox: devbox, template_revision: "3"))
      refute DevboxInstance.outdated?(insert(:devbox_instance, devbox: devbox, template_revision: nil))
      # until the gateway reports, an instance holds the template name console created it with
      refute DevboxInstance.outdated?(insert(:devbox_instance, devbox: devbox, template_revision: "devbox-r2"))
      refute DevboxInstance.outdated?(insert(:devbox_instance, devbox: devbox, template_revision: "2", status: :completed))
      # a box whose operator doesn't report the number yet
      refute DevboxInstance.outdated?(insert(:devbox_instance, devbox: insert(:devbox), template_revision: "2"))
      # an agent run's box is never moved
      refute DevboxInstance.outdated?(insert(:devbox_instance, devbox: devbox, template_revision: "2", managed_run_id: Ecto.UUID.generate()))
    end

    test "the query agrees" do
      devbox = insert(:devbox, revision: 3)
      old = insert(:devbox_instance, devbox: devbox, template_revision: "2")
      insert(:devbox_instance, devbox: devbox, template_revision: "3")
      insert(:devbox_instance, devbox: devbox, template_revision: nil)
      insert(:devbox_instance, devbox: devbox, template_revision: "devbox-r2")
      insert(:devbox_instance, devbox: devbox, template_revision: "2", status: :cancelled)
      insert(:devbox_instance, devbox: insert(:devbox), template_revision: "2")
      insert(:devbox_instance, devbox: devbox, template_revision: "2", managed_run_id: Ecto.UUID.generate())

      assert Updates.outdated_count(devbox.id) == 1
      [%{id: id}] = DevboxInstance.for_devbox(devbox.id) |> DevboxInstance.live() |> DevboxInstance.outdated() |> Repo.all()
      assert id == old.id
    end
  end

  describe "#rebase_instance/2" do
    test "an owner can update their outdated instance, which the gateway reports on" do
      inst = outdated_instance()
      me = self()
      expect(Control.Test, :rebase_instance, fn %{id: id}, opts ->
        send(me, {:rebase, id, opts})
        {:ok, %{accepted: true}}
      end)

      {:ok, same} = Updates.rebase_instance(inst.id, inst.user)

      # console records nothing itself: the move's progress arrives with the instance's status
      refute same.rebase_state
      id = inst.id
      assert_receive {:rebase, ^id, %{principal: %{id: user_id}} = opts}
      assert user_id == inst.user.id
      refute opts[:only_if_idle]
    end

    test "it refuses an instance that is already current, has ended, serves an agent run, or isn't yours" do
      current = outdated_instance(template_revision: "3")
      {:error, msg} = Updates.rebase_instance(current.id, current.user)
      assert msg =~ "already on its box's current revision"

      ended = outdated_instance(status: :completed)
      {:error, _} = Updates.rebase_instance(ended.id, ended.user)

      managed = outdated_instance(managed_run_id: Ecto.UUID.generate())
      {:error, _} = Updates.rebase_instance(managed.id, managed.user)

      inst = outdated_instance()
      {:error, _} = Updates.rebase_instance(inst.id, insert(:user))
    end

    test "a gateway failure is returned and leaves the instance as it was" do
      inst = outdated_instance()
      expect(Control.Test, :rebase_instance, fn _, _ -> {:error, :not_connected} end)

      {:error, %{extensions: %{code: "CLUSTER_OFFLINE"}}} = Updates.rebase_instance(inst.id, inst.user)

      refute refetch(inst).rebase_state
    end
  end

  defp outdated_instance(attrs \\ []) do
    user = insert(:user)
    wb = insert(:workbench, read_bindings: [%{user_id: user.id}])
    insert(:devbox_instance, Keyword.merge([template_revision: "2", devbox: insert(:devbox, revision: 3), user: user, workbench: wb], attrs))
  end
end
