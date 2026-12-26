defmodule Console.Deployments.StacksTest do
  use Console.DataCase, async: true
  use Mimic
  import Ecto.Query, only: [from: 2]
  alias Console.PubSub
  alias Console.Schema.{StackRun, StackInfracostResource}
  alias Console.Deployments.{Stacks, Settings, Tar}
  alias Console.Deployments.Git.Discovery

  describe "#create_stack/2" do
    test "project writers can only create stacks on clusters they can write" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      repo = insert(:git_repository)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      hidden = insert(:cluster)
      attrs = fn cluster -> %{
        name: "stack-#{cluster.id}",
        type: :terraform,
        repository_id: repo.id,
        cluster_id: cluster.id,
        project_id: project.id,
        git: %{ref: "main", folder: "terraform"}
      } end

      {:error, _} = Stacks.create_stack(attrs.(hidden), user)
      {:ok, _} = Stacks.create_stack(attrs.(cluster), user)
    end

    test "cluster writers can't create a stack in a project they can't write" do
      user = insert(:user)
      project = insert(:project)
      repo = insert(:git_repository)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])

      {:error, _} = Stacks.create_stack(%{
        name: "elsewhere",
        type: :terraform,
        repository_id: repo.id,
        cluster_id: cluster.id,
        project_id: project.id,
        git: %{ref: "main", folder: "terraform"}
      }, user)
    end

    test "a new stack's own write bindings don't let its creator create it" do
      user = insert(:user)
      project = insert(:project)
      repo = insert(:git_repository)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])

      {:error, _} = Stacks.create_stack(%{
        name: "self-granted",
        type: :terraform,
        repository_id: repo.id,
        cluster_id: cluster.id,
        project_id: project.id,
        git: %{ref: "main", folder: "terraform"},
        read_bindings: [],
        write_bindings: [%{user_id: user.id}]
      }, user)
    end

    test "admins can create a stack" do
      cluster = insert(:cluster)
      repo = insert(:git_repository)

      {:ok, stack} = Stacks.create_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        repository_id: repo.id,
        cluster_id: cluster.id,
        project_id: nil,
        git: %{ref: "main", folder: "terraform"},
      }, admin_user())

      assert stack.name == "my-stack"
      assert stack.type == :terraform
      assert stack.approval
      assert stack.repository_id == repo.id
      assert stack.cluster_id == cluster.id
      assert stack.git.ref == "main"
      assert stack.git.folder == "terraform"
      assert stack.project_id == Settings.default_project!().id

      assert_receive {:event, %PubSub.StackCreated{item: ^stack}}
    end

    test "admins can create a stack with an associated cron" do
      cluster = insert(:cluster)
      repo = insert(:git_repository)

      {:ok, stack} = Stacks.create_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        repository_id: repo.id,
        cluster_id: cluster.id,
        cron: %{crontab: "*/5 * * * *"},
        project_id: nil,
        git: %{ref: "main", folder: "terraform"},
      }, admin_user())

      assert stack.name == "my-stack"
      assert stack.type == :terraform
      assert stack.approval
      assert stack.repository_id == repo.id
      assert stack.cluster_id == cluster.id
      assert stack.git.ref == "main"
      assert stack.git.folder == "terraform"
      assert stack.project_id == Settings.default_project!().id

      assert stack.cron.crontab == "*/5 * * * *"
      assert stack.cron.next_run_at
      assert stack.cron.stack_id == stack.id

      assert_receive {:event, %PubSub.StackCreated{item: ^stack}}
    end

    test "project writers can create a stack" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      cluster = insert(:cluster, project: project)
      repo = insert(:git_repository)

      {:ok, stack} = Stacks.create_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        repository_id: repo.id,
        project_id: project.id,
        cluster_id: cluster.id,
        git: %{ref: "main", folder: "terraform"},
      }, user)

      assert stack.name == "my-stack"
      assert stack.type == :terraform
      assert stack.approval
      assert stack.repository_id == repo.id
      assert stack.cluster_id == cluster.id
      assert stack.git.ref == "main"
      assert stack.git.folder == "terraform"
    end

    test "non-cluster writers cannot create a stack" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      cluster = insert(:cluster)
      repo = insert(:git_repository)

      {:error, _} = Stacks.create_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        repository_id: repo.id,
        project_id: project.id,
        cluster_id: cluster.id,
        git: %{ref: "main", folder: "terraform"},
      }, user)
    end

    test "random users cannot create" do
      cluster = insert(:cluster)
      repo = insert(:git_repository)
      user = insert(:user)

      {:error, _} = Stacks.create_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        repository_id: repo.id,
        cluster_id: cluster.id,
        write_bindings: [%{user_id: user.id}],
        git: %{ref: "main", folder: "terraform"},
      }, user)
    end
  end

  describe "#update_stack/3" do
    test "a stack can't be moved to a cluster its writer can't write" do
      user = insert(:user)
      repo = insert(:git_repository)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      hidden = insert(:cluster)
      stack = insert(:stack, repository: repo, cluster: cluster, write_bindings: [%{user_id: user.id}])
      attrs = fn cluster -> %{name: stack.name, type: :terraform, cluster_id: cluster.id, git: %{ref: "main", folder: "terraform"}} end

      {:error, _} = Stacks.update_stack(attrs.(hidden), stack.id, user)
      assert Console.Repo.reload!(stack).cluster_id == cluster.id
      {:ok, _} = Stacks.update_stack(attrs.(cluster), stack.id, user)
    end

    test "stack writers can update" do
      user = insert(:user)
      repo = insert(:git_repository)
      cluster = insert(:cluster)

      {:ok, stack} = Stacks.create_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        repository_id: repo.id,
        cluster_id: cluster.id,
        environment: [%{name: "first", value: "value"}, %{name: "second", value: "value2"}],
        files: [%{path: "some-file", content: "blah"}, %{path: "other-file", content: "blahblah"}],
        git: %{ref: "main", folder: "terraform"},
        write_bindings: [%{user_id: user.id}]
      }, admin_user())

      {:ok, updated} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        environment: [%{name: "first", value: "value"}, %{name: "second", value: "value2"}],
        files: [%{path: "some-file", content: "blah"}, %{path: "other-file", content: "blahblah"}],
        git: %{ref: "main", folder: "terraform"},
      }, stack.id, user)

      assert updated.name == "my-stack"
      assert updated.type == :terraform
      assert updated.approval
      assert updated.git.ref == "main"
      assert updated.git.folder == "terraform"
      refute updated.runnable

      assert_receive {:event, %PubSub.StackUpdated{item: ^updated}}
    end

    test "if it makes a meaningful change, a run will be auto-created" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["new-folder/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, stack} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        git: %{ref: "main", folder: "new-folder"},
      }, stack.id, user)

      assert stack.name == "my-stack"
      assert stack.type == :terraform
      assert stack.approval
      assert stack.git.ref == "main"
      assert stack.git.folder == "new-folder"

      [_] = StackRun.for_stack(stack.id) |> Console.Repo.all()

      assert_receive {:event, %PubSub.StackUpdated{item: ^stack}}
    end

    test "it will trigger the latest run if there's a meaningful change" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], status: :successful)
      run = insert(:stack_run, stack: stack, git: %{ref: "new-sha"}, dry_run: false)
      insert(:stack_run, stack: stack, git: %{ref: "other-sha"}, dry_run: true)

      {:ok, stack} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        git: %{ref: "main", folder: "new-folder"},
      }, stack.id, user)

      assert stack.name == "my-stack"
      assert stack.type == :terraform
      assert stack.status == :queued
      assert stack.approval
      assert stack.git.ref == "main"
      assert stack.git.folder == "new-folder"

      created = Stacks.latest_run(stack.id)
      refute created.id == run.id
      assert created.git.ref == "new-sha"
      assert created.git.folder == stack.git.folder
    end

    test "still updates the stack when a run-stage policy blocks the spawned run" do
      user = insert(:user)
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], status: :successful)
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      insert(:stack_run, stack: stack, git: %{ref: "new-sha"}, dry_run: false)

      {:ok, updated} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        git: %{ref: "main", folder: "new-folder"},
      }, stack.id, user)

      assert updated.git.folder == "new-folder"
      assert Stacks.latest_run(updated.id).git.ref == "new-sha"
    end

    test "you can update bindings" do
      user = admin_user()
      stack = insert(:stack)

      {:ok, stack} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        git: %{ref: "main", folder: "terraform"},
        write_bindings: [%{user_id: user.id}]
      }, stack.id, user)

      assert stack.name == "my-stack"
      assert stack.type == :terraform
      assert stack.approval
      assert stack.git.ref == "main"
      assert stack.git.folder == "terraform"

      assert Enum.find(stack.write_bindings, & &1.user_id == user.id)

      assert_receive {:event, %PubSub.StackUpdated{item: ^stack}}
    end

    test "you cannot update agent id" do
      stack = insert(:stack, agent_id: "agent-id")

      {:error, _} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        git: %{ref: "main", folder: "terraform"},
        agent_id: "other-agent-id"
      }, stack.id, admin_user())
    end

    test "random users cannot update" do
      stack = insert(:stack)
      user = insert(:user)

      {:error, _} = Stacks.update_stack(%{
        name: "my-stack",
        type: :terraform,
        approval: true,
        write_bindings: [%{user_id: user.id}],
        git: %{ref: "main", folder: "terraform"}
      }, stack.id, user)
    end
  end

  describe "#delete_stack/2" do
    test "stack writers can delete" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])

      {:ok, deleted} = Stacks.delete_stack(stack.id, user)

      assert deleted.id == stack.id
      assert deleted.deleted_at

      assert_receive {:event, %PubSub.StackDeleted{item: ^deleted}}
    end

    test "random users cannot delete" do
      stack = insert(:stack)

      {:error, _} = Stacks.delete_stack(stack.id, insert(:user))
    end
  end

  describe "#detach_stack/2" do
    test "stack writers can delete" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])

      {:ok, deleted} = Stacks.detach_stack(stack.id, user)

      assert deleted.id == stack.id
      refute refetch(stack)

      assert_receive {:event, %PubSub.StackDetached{item: ^deleted}}
    end

    test "random users cannot delete" do
      stack = insert(:stack)

      {:error, _} = Stacks.detach_stack(stack.id, insert(:user))
    end
  end

  describe "#restore_stack" do
    test "it can remove deletion state and cancel the destroy run" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], deleted_at: Timex.now())
      run = insert(:stack_run, stack: stack, status: :pending_approval)
      {:ok, stack} = Console.Schema.Stack.delete_changeset(stack, %{delete_run_id: run.id})
                     |> Console.Repo.update()

      {:ok, deleted} = Stacks.restore_stack(stack.id, user)

      assert deleted.id == stack.id
      assert deleted.deleted_at == nil
      assert deleted.delete_run_id == nil

      assert refetch(run).status == :cancelled
    end

    test "non-writers cannot restore" do
      stack = insert(:stack, deleted_at: Timex.now())

      {:error, _} = Stacks.restore_stack(stack.id, insert(:user))
    end
  end

  describe "#require_approval/2" do
    test "project writers can require approval on all stacks in a project" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      other = insert(:project)
      stack1 = insert(:stack, project: project, approval: false)
      stack2 = insert(:stack, project: project, approval: false)
      ignored = insert(:stack, project: other, approval: false)

      {:ok, 2} = Stacks.require_approval(project.id, user)

      assert refetch(stack1).approval
      assert refetch(stack2).approval
      refute refetch(ignored).approval
    end

    test "random users cannot require approval" do
      project = insert(:project)
      insert(:stack, project: project, approval: false)

      {:error, _} = Stacks.require_approval(project.id, insert(:user))
    end
  end

  describe "#spawn/1" do
    test "it can create a run in response to a stack cron" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        sha: "old-sha"
      )
      cron = insert(:stack_cron, stack: stack)

      {:ok, run} = Stacks.spawn_cron(cron)

      assert run.stack_id == stack.id
      assert run.message

      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "old-sha"
      assert run.git.folder == stack.git.folder
      [first, second, third] = run.steps

      assert first.cmd == "terraform"
      assert first.args == ["init", "-upgrade"]
      assert first.index == 0

      assert second.cmd == "terraform"
      assert second.args == ["plan"]
      assert second.index == 1

      assert third.cmd == "terraform"
      assert third.args == ["apply", "terraform.tfplan"]
      assert third.index == 2

      cron = refetch(cron)
      assert cron.last_run_at
      assert Timex.after?(cron.next_run_at, cron.last_run_at)
    end

    test "it can handle cron configuration overrides" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        sha: "old-sha"
      )
      cron = insert(:stack_cron, stack: stack, overrides: %{terraform: %{parallelism: 10}})

      {:ok, run} = Stacks.spawn_cron(cron)

      assert run.stack_id == stack.id
      assert run.message
      assert run.configuration.terraform.parallelism == 10

      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "old-sha"
      assert run.git.folder == stack.git.folder
      [first, second, third] = run.steps

      assert first.cmd == "terraform"
      assert first.args == ["init", "-upgrade"]
      assert first.index == 0

      assert second.cmd == "terraform"
      assert second.args == ["plan"]
      assert second.index == 1

      assert third.cmd == "terraform"
      assert third.args == ["apply", "terraform.tfplan"]
      assert third.index == 2

      cron = refetch(cron)
      assert cron.last_run_at
      assert Timex.after?(cron.next_run_at, cron.last_run_at)
    end

    test "skips the run and still stamps last_run_at when a run-stage policy denies" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack,
        git: %{ref: "main", folder: "terraform"},
        sha: "old-sha"
      )
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      cron = insert(:stack_cron, stack: stack)

      assert {:error, "denied by stack policy: frozen"} = Stacks.spawn_cron(cron)
      assert [] == StackRun.for_stack(stack.id) |> Console.Repo.all()
      assert refetch(cron).last_run_at
    end
  end

  describe "#poll/1" do
    test "it can create a new run when the sha changes" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"}
      )
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)

      assert run.stack_id == stack.id
      assert run.status == :queued
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      [first, second, third] = run.steps

      assert first.cmd == "terraform"
      assert first.args == ["init", "-upgrade"]
      assert first.index == 0

      assert second.cmd == "terraform"
      assert second.args == ["plan"]
      assert second.index == 1

      assert third.cmd == "terraform"
      assert third.args == ["apply", "terraform.tfplan"]
      assert third.index == 2

      stack = refetch(stack)
      assert stack.sha == "new-sha"
      assert stack.next_poll_at
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      [_] = StackRun.for_stack(stack.id) |> Console.Repo.all()
      assert_receive {:event, %PubSub.StackStatusChanged{item: %{id: stack_id, sha: "new-sha"}}}
      assert stack_id == stack.id
      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)
    end

    test "it will not create a new run if there are no file changes" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"}
      )
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:error, "no changes"} end)

      {:error, _} = Stacks.poll(stack)

      assert refetch(stack).polled_sha == "new-sha"
    end

    test "it can create a new run with hooks interleaved" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        actor: build(:user),
        configuration: %{
          version: "1.5.0",
          hooks: [
            %{cmd: "echo", args: ["hello world"], after_stage: :plan}
          ]
        }
      )
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)

      assert run.stack_id == stack.id
      assert run.status == :queued
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      assert run.actor_id == stack.actor_id
      [first, second, third, fourth] = run.steps

      assert first.cmd == "terraform"
      assert first.args == ["init", "-upgrade"]
      assert first.index == 0

      assert second.cmd == "terraform"
      assert second.args == ["plan"]
      assert second.index == 1

      assert third.cmd == "echo"
      assert third.args == ["hello world"]
      assert third.index == 2

      assert fourth.cmd == "terraform"
      assert fourth.args == ["apply", "terraform.tfplan"]
      assert fourth.index == 3

      stack = refetch(stack)
      assert stack.sha == "new-sha"
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      [_] = StackRun.for_stack(stack.id) |> Console.Repo.all()
      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)
    end

    test "it can create a new run with a stack definition" do
      definition = insert(:stack_definition, steps: [
        %{cmd: "echo", args: ["hello world"], stage: :plan},
        %{cmd: "sleep", args: ["100"], stage: :apply}
      ])
      stack = insert(:stack,
        definition: definition,
        type: :custom,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"}
      )
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)

      assert run.stack_id == stack.id
      assert run.status == :queued
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      [first, second] = run.steps

      assert first.cmd == "echo"
      assert first.args == ["hello world"]
      assert first.index == 0
      assert first.stage == :plan

      assert second.cmd == "sleep"
      assert second.args == ["100"]
      assert second.index == 1
      assert second.stage == :apply

      stack = refetch(stack)
      assert stack.sha == "new-sha"
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      [_] = StackRun.for_stack(stack.id) |> Console.Repo.all()
      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)
    end

    test "it can create a new delete run for a stack with a stack definition" do
      definition = insert(:stack_definition, delete_steps: [
        %{cmd: "echo", args: ["hello world"], stage: :plan},
        %{cmd: "sleep", args: ["100"], stage: :apply}
      ])

      stack = insert(:stack,
        definition: definition,
        type: :custom,
        deleted_at: Timex.now(),
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"}
      )

      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)
      assert run.stack_id == stack.id
      assert run.status == :queued
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      [first, second] = run.steps
      assert first.cmd == "echo"
      assert first.args == ["hello world"]
      assert first.index == 0
      assert first.stage == :plan
      assert second.cmd == "sleep"
      assert second.args == ["100"]
      assert second.index == 1
      assert second.stage == :apply

      stack = refetch(stack)
      assert stack.sha == "new-sha"
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      [_] = StackRun.for_stack(stack.id) |> Console.Repo.all()
      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)
    end

    test "it can create a new run from a pr if the sha changes" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        sha: "old-sha"
      )
      pr = insert(:pull_request, stack: stack)
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(pr)

      assert run.stack_id == stack.id
      assert run.pull_request_id == pr.id
      assert run.status == :queued
      assert run.dry_run
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      [first, second] = run.steps

      assert first.cmd == "terraform"
      assert first.args == ["init", "-upgrade"]
      assert first.index == 0

      assert second.cmd == "terraform"
      assert second.args == ["plan"]
      assert second.index == 1

      stack = refetch(stack)
      assert stack.sha == "old-sha"
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)

      %{pull_request: sideload} = Console.Repo.preload(run, [:pull_request])
      assert sideload.id == pr.id

      pr = refetch(pr)
      assert pr.sha == "new-sha"
      assert pr.next_poll_at
    end

    test "defers polling a pr when sha discovery fails" do
      stack = insert(:stack,
        git: %{ref: "main", folder: "terraform"},
        sha: "old-sha"
      )
      pr = insert(:pull_request, stack: stack)

      expect(Discovery, :sha, fn _, _ -> {:error, "git unavailable"} end)

      assert {:error, "git unavailable"} = Stacks.poll(pr)

      pr = refetch(pr)
      assert DateTime.after?(pr.next_poll_at, DateTime.utc_now())
    end

    test "it can create a new run an ansible stack" do
      stack = insert(:stack,
        type: :ansible,
        environment: [%{name: "ENV", value: "1"}],
        configuration: %{ansible: %{supports_check: true, playbook: "main.yaml"}},
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "ansible"},
        sha: "old-sha"
      )
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["ansible/main.yaml"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)

      assert run.stack_id == stack.id
      assert run.status == :queued
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      [first, second] = run.steps

      assert first.cmd == "ansible-playbook"
      assert first.args == ["main.yaml", "--diff", "--check"]
      assert first.stage == :plan
      assert first.index == 0

      assert second.cmd == "ansible-playbook"
      assert second.args == ["main.yaml"]
      assert second.stage == :apply
      assert second.index == 1

      stack = refetch(stack)
      assert stack.sha == "new-sha"
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)
    end

    test "it can create a new run an ansible stack with custom configs" do
      stack = insert(:stack,
        type: :ansible,
        configuration: %{
          ansible: %{
            playbook: "upgrade.yaml",
            additional_args: ["--some-arg"],
            inventory: "inventory.yaml"
          },
        },
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "ansible"},
        sha: "old-sha"
      )
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["ansible/main.yaml"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)

      assert run.stack_id == stack.id
      assert run.status == :queued
      assert run.message == "a commit message"
      assert run.committer == "dev@example.com"
      assert run.cluster_id == stack.cluster_id
      assert run.repository_id == stack.repository_id
      assert run.git.ref == "new-sha"
      assert run.git.folder == stack.git.folder
      [first] = run.steps

      assert first.cmd == "ansible-playbook"
      assert first.args == ["upgrade.yaml", "-i", "inventory.yaml", "--some-arg"]
      assert first.stage == :apply
      assert first.index == 0

      stack = refetch(stack)
      assert stack.sha == "new-sha"
      %{environment: [_], files: [_]} = Console.Repo.preload(stack, [:environment, :files])

      assert_receive {:event, %PubSub.StackRunCreated{item: ^run}}, :timer.seconds(10)
    end

    test "it will ignore if the shas are the same" do
      stack = insert(:stack, sha: "old-sha")
      expect(Discovery, :sha, fn _, _ -> {:ok, "old-sha"} end)

      {:error, _} = Stacks.poll(stack)
    end

    test "does not create a run or consume the sha when a run-stage policy denies" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, sha: "old-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      assert {:error, "denied by stack policy: frozen"} = Stacks.poll(stack)

      stack = refetch(stack)
      assert stack.sha == "old-sha"
      refute stack.polled_sha == "new-sha"
      assert [] == StackRun.for_stack(stack.id) |> Console.Repo.all()
    end

    test "retries a previously denied poll after the run-stage policy is removed" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, sha: "old-sha")
      association = insert(:stack_policy, stack: stack, policy: policy, type: :run)
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      assert {:error, "denied by stack policy: frozen"} = Stacks.poll(stack)
      Console.Repo.delete!(association)

      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(refetch(stack))
      assert run.git.ref == "new-sha"
      assert refetch(stack).sha == "new-sha"
    end

    test "approval-stage policies do not block run creation" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "always"}] if true
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"})
      insert(:stack_policy, stack: stack, policy: policy, type: :approval)
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(stack)
      assert run.git.ref == "new-sha"
    end

    test "does not create a pr dry run or advance the pr sha when a run-stage policy denies" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, sha: "old-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      pr = insert(:pull_request, stack: stack)
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      assert {:error, "denied by stack policy: frozen"} = Stacks.poll(pr)
      refute refetch(pr).sha == "new-sha"
      assert [] == StackRun.for_stack(stack.id) |> Console.Repo.all()
    end

    test "allows pr dry runs when the policy exempts them" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
          not input.run.dry_run
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, sha: "old-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      pr = insert(:pull_request, stack: stack)
      expect(Discovery, :sha, fn _, _ -> {:ok, "new-sha"} end)
      expect(Discovery, :changes, fn _, _, _, _ -> {:ok, ["terraform/main.tf"], "a commit message", "dev@example.com"} end)

      {:ok, run} = Stacks.poll(pr)
      assert run.dry_run
      assert run.pull_request_id == pr.id
    end
  end

  describe "#post_comment/1" do
    test "it can post a comment to a pr" do
      run = insert(:stack_run,
        state: build(:stack_state),
        status: :pending_approval,
        pull_request: build(:pull_request, url: "https://github.com/pluralsh/console/pull/10"),
        stack: build(:stack, connection: build(:scm_connection))
      )

      expect(Tentacat.Pulls.Reviews, :create, fn _, _, _, _, _ -> {:ok, %{"id" => "id"}, :ok} end)

      {:ok, updated} = Stacks.post_comment(run)

      assert updated.scm_state.comment_id == "id"
    end

    test "it can post an ai plan summary to a pr" do
      run = insert(:stack_run,
        status: :pending_approval,
        pull_request: build(:pull_request, url: "https://github.com/pluralsh/console/pull/10"),
        stack: build(:stack, connection: build(:scm_connection))
      )

      expect(Tentacat.Pulls.Reviews, :create, fn _, _, _, _, %{"body" => body} ->
        assert String.contains?(body, "Plan Summary")
        assert String.contains?(body, "safe to apply")
        {:ok, %{"id" => "id"}, :ok}
      end)

      {:ok, updated} = Stacks.post_plan_comment(run, "## Safety Assessment\n\nsafe to apply")

      assert updated.scm_state.ai_comment_id == "id"
    end

    test "it includes failed step logs in the github pr comment body" do
      run = insert(:stack_run,
        status: :failed,
        pull_request: build(:pull_request, url: "https://github.com/pluralsh/console/pull/10"),
        stack: build(:stack, connection: build(:scm_connection))
      )

      step = insert(:run_step, run: run, status: :failed, index: 1)
      insert(:run_log, step: step, logs: "first line\n")
      insert(:run_log, step: step, logs: "second line\n")

      expect(Tentacat.Pulls.Reviews, :create, fn _, _, _, _, %{"body" => comment} ->
        assert String.contains?(comment, "Failed to generate a plan for this PR")
        assert String.contains?(comment, "<details>")
        assert String.contains?(comment, "first line\nsecond line\n")

        {:ok, %{"id" => "id"}, :ok}
      end)

      {:ok, updated} = Stacks.post_comment(run)

      assert updated.scm_state.comment_id == "id"
    end
  end

  describe "#restart_run/2" do
    test "it can recreate the run for a stack if still on the sha" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        sha: "some-sha"
      )
      run = insert(:stack_run, git: %{ref: "some-sha"}, stack: stack)

      {:ok, new_run} = Stacks.restart_run(run.id, admin_user())

      assert new_run.stack_id == stack.id
      assert new_run.git.ref == "some-sha"
    end

    test "it cannot restart if on the wrong sha" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        sha: "some-sha"
      )
      run = insert(:stack_run, git: %{ref: "wrong-sha"}, stack: stack)

      {:error, _} = Stacks.restart_run(run.id, admin_user())
    end

    test "non-writers cannot restart" do
      stack = insert(:stack,
        environment: [%{name: "ENV", value: "1"}],
        files: [%{path: "test.txt", content: "test"}],
        git: %{ref: "main", folder: "terraform"},
        sha: "some-sha"
      )
      run = insert(:stack_run, git: %{ref: "some-sha"}, stack: stack)

      {:error, _} = Stacks.restart_run(run.id, insert(:user))
    end

    test "does not restart when a run-stage policy denies" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, sha: "some-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      run = insert(:stack_run, git: %{ref: "some-sha"}, stack: stack)

      assert {:error, "denied by stack policy: frozen"} = Stacks.restart_run(run.id, admin_user())
      assert 1 == StackRun.for_stack(stack.id) |> Console.Repo.aggregate(:count)
    end
  end

  describe "#trigger_run/2" do
    test "admins can trigger a new run for a stack" do
      stack = insert(:stack,  git: %{ref: "main", folder: "terraform"})
      run = insert(:stack_run, stack: stack, git: %{ref: "some-sha"})

      {:ok, new_run} = Stacks.trigger_run(stack.id, admin_user())

      assert new_run.git.ref == run.git.ref
    end

    test "non-admins cannot trigger" do
      stack = insert(:stack)
      insert(:stack_run, stack: stack, git: %{ref: "some-sha"})

      {:error, _} = Stacks.trigger_run(stack.id, insert(:user))
    end

    test "returns the deny reason when a run-stage policy blocks creation" do
      user = admin_user()
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"})
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      insert(:stack_run, stack: stack, git: %{ref: "some-sha"})

      assert {:error, "denied by stack policy: frozen"} = Stacks.trigger_run(stack.id, user)
    end
  end

  describe "#create_run/3" do
    test "blocks run creation when a run-stage policy denies" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "blocked committer"}] if {
          input.stage == "run"
          input.commit.committer == "bad@example.com"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, sha: "old-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :run)

      assert {:error, "denied by stack policy: blocked committer"} =
               Stacks.create_run(stack, "new-sha", %{
                 message: "msg",
                 committer: "bad@example.com",
                 trigger: %{source: :git}
               })
      assert refetch(stack).sha == "old-sha"
      assert [] == StackRun.for_stack(stack.id) |> Console.Repo.all()
    end

    test "creates a run when the run-stage policy does not deny" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "blocked committer"}] if {
          input.stage == "run"
          input.commit.committer == "bad@example.com"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"})
      insert(:stack_policy, stack: stack, policy: policy, type: :run)

      {:ok, run} = Stacks.create_run(stack, "new-sha", %{
        message: "msg",
        committer: "alice@example.com",
        trigger: %{source: :git}
      })
      assert run.git.ref == "new-sha"
      assert run.committer == "alice@example.com"
    end

    test "allows destroy runs when the policy exempts them" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
          not input.run.destroy
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, deleted_at: Timex.now())
      insert(:stack_policy, stack: stack, policy: policy, type: :run)

      {:ok, run} = Stacks.create_run(stack, stack.sha || "sha", %{
        message: "destroying stack",
        trigger: %{source: :destroy}
      })
      assert run.destroy
    end

    test "denies runs with malformed variables" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "TF_VAR_environment must be staging or production"}] if {
          input.stage == "run"
          env := object.get(input.variables, "environment", "")
          env != "staging"
          env != "production"
        }
        """)
      )
      stack = insert(:stack, git: %{ref: "main", folder: "terraform"}, variables: %{"environment" => "dev"})
      insert(:stack_policy, stack: stack, policy: policy, type: :run)

      assert {:error, "denied by stack policy: TF_VAR_environment must be staging or production"} =
               Stacks.create_run(stack, "new-sha", %{trigger: %{source: :git}})
    end
  end

  describe "#dequeue/1" do
    test "tries to dequeue the next wet run of the stack" do
      stack = insert(:stack)
      insert(:stack_run, stack: stack, status: :successful)
      :timer.sleep(1)
      run = insert(:stack_run, stack: stack, status: :queued)

      {:ok, dequeued} = Stacks.dequeue(stack)

      assert dequeued.id == run.id
      assert dequeued.status == :pending

      assert_receive {:event, %PubSub.StackRunUpdated{item: ^dequeued}}
    end

    test "tries to dequeue the next dry pr run of the stack for a pr" do
      stack = insert(:stack)
      pr = insert(:pull_request, stack: stack)
      insert(:stack_run, stack: stack, status: :successful, pull_request: pr, dry_run: true)
      :timer.sleep(1)
      insert(:stack_run, stack: stack, status: :queued)
      :timer.sleep(1)
      run = insert(:stack_run, stack: stack, status: :queued, pull_request: pr, dry_run: true)

      {:ok, dequeued} = Stacks.dequeue(pr)

      assert dequeued.id == run.id
      assert dequeued.status == :pending

      assert_receive {:event, %PubSub.StackRunUpdated{item: ^dequeued}}
    end

    test "it will fail if the stack is currently running" do
      stack = insert(:stack)
      insert(:stack_run, stack: stack, status: :pending)
      :timer.sleep(1)
      insert(:stack_run, stack: stack, status: :queued)

      {:error, _} = Stacks.dequeue(stack)
    end

    test "it will dequeue wet runs while a pr dry run is running" do
      stack = insert(:stack)
      pr = insert(:pull_request, stack: stack)
      insert(:stack_run, stack: stack, status: :pending, pull_request: pr, dry_run: true)
      :timer.sleep(1)
      run = insert(:stack_run, stack: stack, status: :queued)

      {:ok, dequeued} = Stacks.dequeue(stack)

      assert dequeued.id == run.id
      assert dequeued.status == :pending
    end

    test "it will fail if the pr is currently running a dry run" do
      stack = insert(:stack)
      pr = insert(:pull_request, stack: stack)
      insert(:stack_run, stack: stack, status: :pending, pull_request: pr, dry_run: true)
      :timer.sleep(1)
      insert(:stack_run, stack: stack, status: :queued, pull_request: pr, dry_run: true)

      {:error, _} = Stacks.dequeue(pr)
    end

    test "it will dequeue dry pr runs while a wet run is running" do
      stack = insert(:stack)
      pr = insert(:pull_request, stack: stack)
      insert(:stack_run, stack: stack, status: :pending)
      :timer.sleep(1)
      run = insert(:stack_run, stack: stack, status: :queued, pull_request: pr, dry_run: true)

      {:ok, dequeued} = Stacks.dequeue(pr)

      assert dequeued.id == run.id
      assert dequeued.status == :pending
    end

    test "it will fail if there are no runs to dequeue" do
      stack = insert(:stack)
      insert(:stack_run, stack: stack, status: :successful)
      insert(:stack_run, stack: stack, status: :pending)

      {:error, _} = Stacks.dequeue(stack)
    end
  end

  describe "#update_stack_run/3" do
    test "writers can update runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack)

      {:ok, updated} = Stacks.update_stack_run(%{
        status: :successful,
        job_ref: %{namespace: "ns", name: "name"}
      }, run.id, user)

      assert updated.id == run.id
      assert updated.status == :successful
      assert updated.job_ref.namespace == "ns"
      assert updated.job_ref.name == "name"

      assert refetch(stack).status == :successful

      assert_receive {:event, %PubSub.StackRunUpdated{item: ^updated}}
      assert_receive {:event, %PubSub.StackStatusChanged{item: %{id: stack_id, status: :successful}}}
      assert stack_id == stack.id
      refute_receive {:event, %PubSub.StackUpdated{}}
    end

    test "dry runs don't change their stack's status" do
      user  = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run   = insert(:stack_run, stack: stack, dry_run: true)

      {:ok, updated} = Stacks.update_stack_run(%{status: :successful}, run.id, user)

      assert_receive {:event, %PubSub.StackRunUpdated{item: ^updated}}
      refute_receive {:event, %PubSub.StackStatusChanged{}}
    end

    test "writers can attach infracost resources on update" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack)

      {:ok, updated} =
        Stacks.update_stack_run(
          %{
            status: :successful,
            job_ref: %{namespace: "ns", name: "job"},
            infracost_resources: [
              %{
                resource_scope: "breakdown",
                project_name: "default",
                name: "aws_instance.foo",
                resource_type: "aws_instance",
                monthly_cost: "7.3",
                hourly_cost: "0.01"
              }
            ]
          },
          run.id,
          user
        )

      assert updated.id == run.id

      resources = Repo.all(from r in StackInfracostResource, where: r.stack_run_id == ^run.id)
      assert length(resources) == 1
      [res] = resources
      assert res.resource_scope == "breakdown"
      assert res.project_name == "default"
      assert res.name == "aws_instance.foo"
      assert res.stack_id == stack.id
    end

    test "clusters can update runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack)

      {:ok, updated} = Stacks.update_stack_run(%{status: :successful}, run.id, run.cluster)

      assert updated.id == run.id
      assert updated.status == :successful

      assert refetch(stack).status == :successful

      assert_receive {:event, %PubSub.StackRunUpdated{item: ^updated}}
    end

    test "clusters cannot move a cancelled run out of cancelled" do
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack, status: :cancelled)

      {:ok, updated} = Stacks.update_stack_run(%{status: :running, state: %{plan: "some plan"}}, run.id, run.cluster)

      assert updated.status == :cancelled
      assert updated.state.plan == "some plan"
    end

    test "users can still change the status of a cancelled run" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack, status: :cancelled)

      {:ok, updated} = Stacks.update_stack_run(%{status: :running}, run.id, user)

      assert updated.status == :running
    end

    test "random users cannot update runs" do
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack)

      {:error, _} = Stacks.update_stack_run(%{status: :successful}, run.id, insert(:user))
    end

    test "random clusters cannot update runs" do
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack)

      {:error, _} = Stacks.update_stack_run(%{status: :successful}, run.id, insert(:cluster))
    end
  end

  describe "#approve_stack_run/3" do
    test "writers can approve runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack)

      {:ok, approved} = Stacks.approve_stack_run(run.id, user)

      assert approved.id == run.id
      assert approved.approved_at
      assert approved.approver_id == user.id

      assert_receive {:event, %PubSub.StackRunUpdated{item: ^approved}}
    end

    test "random users cannot approve runs" do
      user = insert(:user)
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack)

      {:error, _} = Stacks.approve_stack_run(run.id, user)
    end
  end

  describe "#complete_stack_run/3" do
    test "clusters cannot complete a cancelled run with another status" do
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack, status: :cancelled)

      {:ok, completed} = Stacks.complete_stack_run(%{status: :successful}, run.id, run.cluster)

      assert completed.status == :cancelled
      assert refetch(stack).status == :cancelled
    end

    test "writers can compelete runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack)

      {:ok, completed} = Stacks.complete_stack_run(%{
        status: :successful,
        state: %{plan: "some plan"},
        output: [%{name: "some-output", value: "val"}]
      }, run.id, user)

      assert completed.id == run.id
      assert completed.status == :successful
      [output] = completed.output
      assert output.name == "some-output"
      assert output.value == "val"

      %{output: [output]} = stack = refetch(stack) |> Repo.preload([:output], force: true)
      assert stack.status == :successful
      assert stack.last_successful == completed.git.ref
      assert output.name == "some-output"
      assert output.value == "val"

      assert_receive {:event, %PubSub.StackRunCompleted{item: ^completed}}
      assert_receive {:event, %PubSub.StackStatusChanged{item: %{id: stack_id, last_successful: ref}}}
      assert stack_id == stack.id
      assert ref == completed.git.ref

      # can still complete when completed
      {:ok, _} = Stacks.complete_stack_run(%{
        status: :successful,
        state: %{plan: "some plan"},
        output: [%{name: "some-output", value: "val"}]
      }, run.id, user)
    end

    test "makes a stack immediately ai pollable when its run fails" do
      user = insert(:user)

      stack = insert(:stack,
        status: :successful,
        ai_poll_at: DateTime.add(DateTime.utc_now(), 1, :hour),
        write_bindings: [%{user_id: user.id}]
      )

      run = insert(:stack_run, stack: stack)

      {:ok, _} = Stacks.complete_stack_run(%{status: :failed}, run.id, user)

      stack = refetch(stack)
      assert stack.status == :failed
      assert DateTime.before?(stack.ai_poll_at, DateTime.utc_now())
    end

    test "clusters can complete runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run = insert(:stack_run, stack: stack)

      {:ok, completed} = Stacks.complete_stack_run(%{status: :successful}, run.id, run.cluster)

      assert completed.id == run.id
      assert completed.status == :successful

      assert_receive {:event, %PubSub.StackRunCompleted{item: ^completed}}
    end

    test "writers can attach infracost resources on complete" do
      user  = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      run   = insert(:stack_run, stack: stack)

      {:ok, completed} =
        Stacks.complete_stack_run(
          %{
            status: :successful,
            infracost_resources: [
              %{
                resource_scope: "breakdown",
                project_name: "default",
                name: "aws_instance.bar",
                resource_type: "aws_instance",
                monthly_cost: "12.5"
              }
            ]
          },
          run.id,
          user
        )

      assert completed.id == run.id

      resources = Repo.all(from r in StackInfracostResource, where: r.stack_run_id == ^run.id)
      assert length(resources) == 1
      [res] = resources
      assert res.resource_scope == "breakdown"
      assert res.project_name  == "default"
      assert res.name          == "aws_instance.bar"
      assert res.stack_id      == stack.id
    end

    test "random users cannot complete runs" do
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack)

      {:error, _} = Stacks.complete_stack_run(%{status: :successful}, run.id, insert(:user))
    end

    test "random clusters cannot complete runs" do
      stack = insert(:stack)
      run = insert(:stack_run, stack: stack)

      {:error, _} = Stacks.complete_stack_run(%{status: :successful}, run.id, insert(:cluster))
    end
  end

  describe "#update_run_step/3" do
    test "cluster can update a run step" do
      step = insert(:run_step)

      {:ok, updated} = Stacks.update_run_step(%{status: :running}, step.id, step.run.cluster)

      assert updated.id == step.id
      assert updated.status == :running

      assert_receive {:event, %PubSub.RunStepUpdated{item: ^updated}}
    end

    test "random clusters cannot update steps" do
      step = insert(:run_step)

      {:error, _} = Stacks.update_run_step(%{status: :running}, step.id, insert(:cluster))
    end
  end

  describe "#add_run_logs/3" do
    test "cluster can add run logs" do
      step = insert(:run_step)

      {:ok, log} = Stacks.add_run_logs(%{logs: "some logs"}, step.id, step.run.cluster)

      assert log.step_id == step.id
      assert log.logs == "some logs"
    end

    test "random clusters cannot add logs" do
      step = insert(:run_step)

      {:error, _} = Stacks.add_run_logs(%{content: "some logs"}, step.id, insert(:cluster))
    end
  end

  describe "#create_custom_run/3" do
    test "stack writers can create custom runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], sha: "test-sha")

      {:ok, run} = Stacks.create_custom_run(stack.id, [%{cmd: "echo", args: ["hello world!"]}], user)

      assert run.stack_id == stack.id
      refute run.dry_run
      assert run.git.ref == "test-sha"
      assert run.git.folder == stack.git.folder
      assert run.message == "Custom stack run"

      [step] = run.steps

      assert step.cmd == "echo"
      assert step.args == ["hello world!"]
    end

    test "stack writers can name custom runs" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], sha: "test-sha")

      {:ok, run} =
        Stacks.create_custom_run(
          stack.id,
          [%{cmd: "echo", args: ["hello world!"]}],
          "Restart elasticsearch",
          nil,
          user
        )

      assert run.stack_id == stack.id
      assert run.message == "Restart elasticsearch"
    end

    test "infers command stages from approval requirements" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], sha: "test-sha")

      {:ok, run} = Stacks.create_custom_run(stack.id, [
        %{cmd: "setup", args: [], approve: false},
        %{cmd: "apply", args: [], approve: true},
        %{cmd: "cleanup", args: []}
      ], user)

      assert [
        %{cmd: "setup", stage: :init},
        %{cmd: "apply", stage: :apply},
        %{cmd: "cleanup", stage: :init}
      ] = run.steps
    end

    test "non admins cannot create custom runs" do
      user = insert(:user)
      stack = insert(:stack)

      {:error, _} = Stacks.create_custom_run(stack.id, [%{cmd: "echo", args: ["hello world!"]}], user)
    end

    test "can create custom runs with extremely large args" do
      user = insert(:user)
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], sha: "test-sha")
      long_arg = String.duplicate("a", 2048)

      {:ok, run} = Stacks.create_custom_run(stack.id, [
        %{cmd: "terraform", args: ["init"]},
        %{cmd: "terraform", args: ["import", "some.resource", long_arg]}
      ], user)

      assert [
        %{cmd: "terraform", args: ["init"]},
        %{cmd: "terraform", args: ["import", "some.resource", ^long_arg]}
      ] = run.steps
    end

    test "does not create a custom run when a run-stage policy denies" do
      user = insert(:user)
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], sha: "test-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :run)

      assert {:error, "denied by stack policy: frozen"} =
               Stacks.create_custom_run(stack.id, [%{cmd: "echo", args: ["hello world!"]}], user)
      assert [] == StackRun.for_stack(stack.id) |> Console.Repo.all()
    end

    test "still creates a custom run when only an approval-stage policy is attached" do
      user = insert(:user)
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "frozen"}] if {
          input.stage == "run"
        }
        """)
      )
      stack = insert(:stack, write_bindings: [%{user_id: user.id}], sha: "test-sha")
      insert(:stack_policy, stack: stack, policy: policy, type: :approval)

      {:ok, run} = Stacks.create_custom_run(stack.id, [%{cmd: "echo", args: ["hello"]}], user)

      assert run.stack_id == stack.id
    end
  end

  describe "#create_custom_stack_run/2" do
    test "admins can add custom stack run records" do
      stack = insert(:stack)
      {:ok, csr} = Stacks.create_custom_stack_run(%{
        name: "test",
        stack_id: stack.id,
        commands: [%{cmd: "echo", args: ["hello world"]}]
      }, admin_user())

      assert csr.name == "test"
      assert csr.stack_id == stack.id
      [cmd] = csr.commands

      assert cmd.cmd == "echo"
      assert cmd.args == ["hello world"]
    end

    test "it can upsert non-stack-linked custom stack run records" do
      {:ok, csr} = Stacks.create_custom_stack_run(%{
        name: "test",
        commands: [%{cmd: "echo", args: ["hello world"]}]
      }, admin_user())

      assert csr.name == "test"
      refute csr.stack_id
      [cmd] = csr.commands

      assert cmd.cmd == "echo"
      assert cmd.args == ["hello world"]

      {:ok, updated} = Stacks.update_custom_stack_run(%{
        name: "test",
        commands: [%{cmd: "echo", args: ["hello world"]}]
      }, csr.id, admin_user())

      assert updated.id == csr.id
    end

    test "nonadmins cannot create" do
      stack = insert(:stack)
      {:error, _} = Stacks.create_custom_stack_run(%{
        name: "test",
        stack_id: stack.id,
        commands: [%{cmd: "echo", args: ["hello world"]}]
      }, insert(:user))
    end
  end

  describe "#delete_custom_stack_run/2" do
    test "admins can add custom stack run records" do
      csr = insert(:custom_stack_run)
      {:ok, csr} = Stacks.delete_custom_stack_run(csr.id, admin_user())

      refute refetch(csr)
    end

    test "nonadmins cannot create" do
      csr = insert(:custom_stack_run)
      {:error, _} = Stacks.delete_custom_stack_run(csr.id, insert(:user))
    end
  end

  describe "#create_stack_definition/2" do
    test "admins can create a stack definition" do
      {:ok, def} = Stacks.create_stack_definition(%{
        name: "custom",
        steps: [
          %{cmd: "some", args: ["arg"], stage: :apply}
        ],
        configuration: %{image: "some/image", tag: "0.1.0"}
      }, admin_user())

      assert def.name == "custom"
      assert hd(def.steps).cmd == "some"
      assert hd(def.steps).args == ["arg"]
      assert hd(def.steps).stage == :apply

      assert def.configuration.image == "some/image"
      assert def.configuration.tag == "0.1.0"
    end

    test "non-admins cannot create" do
      {:error, _} = Stacks.create_stack_definition(%{
        name: "custom",
        steps: [
          %{cmd: "some", args: ["arg"], stage: :apply}
        ],
        configuration: %{image: "some/image", tag: "0.1.0"}
      }, insert(:user))
    end
  end

  describe "#update_stack_definition/3" do
    test "admins can update a stack definition" do
      def = insert(:stack_definition)

      {:ok, updated} = Stacks.update_stack_definition(%{description: "something"}, def.id, admin_user())

      assert updated.id == def.id
      assert updated.description == "something"
    end

    test "non-admins cannot update a stack definition" do
      def = insert(:stack_definition)

      {:error, _} = Stacks.update_stack_definition(%{description: "something"}, def.id, insert(:user))
    end
  end

  describe "#delete_stack_definition/2" do
    test "admins can delete a stack definition" do
      def = insert(:stack_definition)

      {:ok, deleted} = Stacks.delete_stack_definition(def.id, admin_user())

      assert deleted.id == def.id
      refute refetch(deleted)
    end

    test "non-admins cannot delete a stack definition" do
      def = insert(:stack_definition)

      {:error, _} = Stacks.delete_stack_definition(def.id, insert(:user))
    end
  end

  describe "#stack_files/2" do
    test "writers can fetch stack files from git tarball" do
      user = insert(:user)
      repo = insert(:git_repository)
      stack = insert(:stack,
        repository: repo,
        git: %{ref: "main", folder: "terraform"},
        write_bindings: [%{user_id: user.id}]
      )

      {:ok, tarball} = Tar.tarball([
        {"main.tf", "resource \"aws_instance\" \"example\" {}"},
        {"variables.tf", "variable \"name\" {}"},
        {"outputs.tf", "output \"id\" {}"}
      ])

      expect(Discovery, :fetch, fn ^repo, _ -> {:ok, tarball} end)

      {:ok, files} = Stacks.stack_files(stack.id, user)

      assert length(files) == 3
      assert Enum.find(files, & &1.path == "main.tf")
      assert Enum.find(files, & &1.path == "variables.tf")
      assert Enum.find(files, & &1.path == "outputs.tf")

      main_tf = Enum.find(files, & &1.path == "main.tf")
      assert main_tf.content == "resource \"aws_instance\" \"example\" {}"
    end

    test "it filters out blacklisted files" do
      user = insert(:user)
      repo = insert(:git_repository)
      stack = insert(:stack,
        repository: repo,
        git: %{ref: "main", folder: "terraform"},
        write_bindings: [%{user_id: user.id}]
      )

      {:ok, tarball} = Tar.tarball([
        {"main.tf", "resource \"aws_instance\" \"example\" {}"},
        {"secret.png", "binary data"},
        {"values.yaml.static", "some values"}
      ])

      expect(Discovery, :fetch, fn ^repo, _ -> {:ok, tarball} end)

      {:ok, files} = Stacks.stack_files(stack.id, user)

      assert length(files) == 1
      assert Enum.find(files, & &1.path == "main.tf")
      refute Enum.find(files, & &1.path == "secret.png")
      refute Enum.find(files, & &1.path == "values.yaml.static")
    end

    test "non-writers cannot fetch stack files" do
      repo = insert(:git_repository)
      stack = insert(:stack,
        repository: repo,
        git: %{ref: "main", folder: "terraform"}
      )

      {:error, _} = Stacks.stack_files(stack.id, insert(:user))
    end
  end

  defp stack_rego(body) do
    """
    package plrl.stack

    sample := 0

    #{body}
    """
  end
end

defmodule Console.Deployments.StacksSyncTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Deployments.{Stacks, Tar}
  alias Console.Deployments.Git.Discovery
  alias Console.AI.{Provider, Tools.ApproveStack}

  describe "#poll/1" do
    test "it will create runs when it detects changes" do
      git = insert(:git_repository, url: "https://github.com/pluralsh/console.git")
      stack = insert(:stack,
        repository: git,
        git: %{ref: "master", folder: "charts"},
        sha: "e136726eb7f3ef1d3578b8b250b1fc1957331a84"
      )

      {:ok, run} = Stacks.poll(stack)

      assert run.status == :queued
      refute run.dry_run
      assert run.message
      assert run.committer
      assert run.stack_id == stack.id
      refute run.git.ref == stack.git.ref
    end
  end

  describe "#tarstream/1" do
    test "it can fetch a tarstream for a standard terraform dir" do
      repo = insert(:git_repository, url: "https://github.com/pluralsh/console.git")
      run = insert(:stack_run, repository: repo, git: %{ref: "master", folder: "charts"})

      {:ok, f} = Stacks.tarstream(run)
      {:ok, content} = Tar.tar_stream(f)

      refute Enum.empty?(content)
    end

    test "it can splice custom policies into stack tarstream" do
      repo = insert(:git_repository, url: "https://github.com/pluralsh/console.git")

      run = insert(:stack_run,
        repository: repo,
        git: %{ref: "master", folder: "charts"},
        policy_engine: %{
          type: :trivy,
          custom_policies: true,
          repository_id: repo.id,
          git: %{ref: "master", folder: "templates"}
        }
      )

      {:ok, _} = Stacks.tarstream(run)
    end
  end

  describe "#plural_creds/1" do
    test "a stack with an actor can create run-bound creds" do
      user = insert(:user)
      run  = insert(:stack_run, actor: user)

      {:ok, %{token: token}} = Stacks.plural_creds(run)

      {:ok, actor, _} = Console.Guardian.resource_from_token(token)

      assert actor.id == user.id
    end

    test "tokens last as long as a run can, since its tools are handed them once" do
      run  = insert(:stack_run, actor: insert(:user))

      {:ok, %{token: token}} = Stacks.plural_creds(run)

      # the deployment operator ends a stack run job after 12 hours, and no sooner than that may the token stop working
      %{"exp" => exp, "iat" => iat} = Console.Guardian.peek(token).claims
      assert exp - iat == 12 * 60 * 60
    end

    test "tokens cannot validate if the stack run has completed" do
      user = insert(:user)
      run  = insert(:stack_run, actor: user, status: :successful)

      {:ok, %{token: token}} = Stacks.plural_creds(run)

      {:error, _} = Console.Guardian.resource_from_token(token)
    end
  end

  describe "stack policy CRUD" do
    test "stack writers can create, update, and delete policy associations" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      stack = insert(:stack, project: project)
      policy = insert(:policy, project: project, type: :stack)
      replacement = insert(:policy, project: project, type: :stack)

      {:ok, association} = Stacks.create_stack_policy(%{policy_id: policy.id}, stack.id, user)
      assert association.stack_id == stack.id
      assert association.policy_id == policy.id

      {:ok, updated} = Stacks.update_stack_policy(%{policy_id: replacement.id}, association.id, user)
      assert updated.policy_id == replacement.id

      {:ok, deleted} = Stacks.delete_stack_policy(updated.id, user)
      assert deleted.id == updated.id
      refute refetch(updated)
    end

    test "requires stack policy type when creating associations" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      stack = insert(:stack, project: project)
      policy = insert(:policy, project: project, type: :workbench)

      assert {:error, "stack policies require a stack policy"} =
               Stacks.create_stack_policy(%{policy_id: policy.id}, stack.id, user)
    end

    test "stack readers cannot manage policy associations" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      stack = insert(:stack, project: project)
      policy = insert(:policy, project: project)
      association = insert(:stack_policy, stack: stack, policy: policy)

      assert {:error, _} = Stacks.create_stack_policy(%{policy_id: policy.id}, stack.id, user)
      assert {:error, _} = Stacks.update_stack_policy(%{policy_id: policy.id}, association.id, user)
      assert {:error, _} = Stacks.delete_stack_policy(association.id, user)
    end

    test "allows attaching the same policy as run and approval" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      stack = insert(:stack, project: project)
      policy = insert(:policy, project: project, type: :stack)

      {:ok, approval} = Stacks.create_stack_policy(%{policy_id: policy.id, type: :approval}, stack.id, user)
      {:ok, run} = Stacks.create_stack_policy(%{policy_id: policy.id, type: :run}, stack.id, user)

      assert approval.type == :approval
      assert run.type == :run
      assert {:error, _} = Stacks.create_stack_policy(%{policy_id: policy.id, type: :run}, stack.id, user)
    end
  end

  describe "#stack_run_approval/1" do
    test "supplies cost and vulnerability information to stack policies" do
      user = insert(:user)
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"message": "expensive vulnerable resource"}] if {
          some cost in input.costs
          cost.name == "aws_instance.web"
          cost.monthly_cost > 100
          cost.raw_resource.tags.environment == "production"

          some violation in input.violations
          violation.severity == "high"
          violation.policy_id == "AVD-AWS-0001"
          some cause in violation.causes
          cause.filename == "main.tf"
          cause.lines[0].content == "resource \\"aws_instance\\" \\"web\\" {"
        }
        """)
      )
      stack = insert(:stack, write_bindings: [%{user_id: user.id}])
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run, stack: stack, status: :pending)

      {:ok, run} = Stacks.update_stack_run(%{
        status: :pending_approval,
        infracost_resources: [
          %{
            resource_scope: "diff",
            project_name: "production",
            name: "aws_instance.web",
            resource_type: "aws_instance",
            monthly_cost: "125.50",
            hourly_cost: "0.17",
            raw_resource: %{"tags" => %{"environment" => "production"}}
          }
        ],
        violations: [
          %{
            severity: :high,
            policy_id: "AVD-AWS-0001",
            policy_url: "https://example.com/AVD-AWS-0001",
            policy_module: "aws",
            title: "Public instance",
            description: "The instance is publicly accessible.",
            resolution: "Restrict public access.",
            causes: [
              %{
                resource: "aws_instance.web",
                filename: "main.tf",
                start: 1,
                end: 3,
                lines: [
                  %{line: 1, content: "resource \"aws_instance\" \"web\" {", first: true, last: false}
                ]
              }
            ]
          }
        ]
      }, run.id, user)

      {:ok, cancelled} = Stacks.stack_run_approval(run)

      assert cancelled.status == :cancelled
      assert cancelled.approval_result.result == :rejected
      assert cancelled.approval_result.reason == "expensive vulnerable resource"
    end

    test "approves a pending run when stack policy approves" do
      bot = insert(:user, bot_name: "console", roles: %{admin: true})
      group = insert(:group, name: "admins")
      actor = insert(:user, email: "owner@example.com")
      insert(:group_member, group: group, user: actor)

      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        approve[{"reason": "safe apply"}] if {
          input.run_type == "apply"
          input.stack.name == "prod-network"
          input.stack.project.name == "infra"
          input.stack.git.ref == "main"
          input.stack.git.folder == "terraform"
          input.commit.committer == "alice@example.com"
          input.commit.sha == "abc123"
          input.actor.email == "owner@example.com"
          "admins" in input.actor.groups
          not destroy
        }

        destroy if {
          some rc in input.plan.resource_changes
          "delete" in rc.change.actions
        }
        """)
      )
      project = insert(:project, name: "infra")
      stack = insert(:stack, name: "prod-network", project: project, git: %{ref: "main", folder: "terraform"})
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run,
        stack: stack,
        status: :pending_approval,
        actor: actor,
        committer: "alice@example.com",
        git: %{ref: "abc123", folder: "terraform"},
        message: "add web instance"
      )
      insert(:stack_state, run: run, plan: "terraform plan", plan_json: terraform_plan(
        resource_changes: [
          tf_resource_change(
            type: "aws_instance",
            name: "web",
            actions: ["create"],
            before: nil,
            after: %{
              "ami" => "ami-0c55b159cbfafe1f0",
              "instance_type" => "t3.micro",
              "tags" => %{"Name" => "web"}
            },
            after_unknown: %{"id" => true, "public_ip" => true}
          )
        ]
      ))

      {:ok, approved} = Stacks.stack_run_approval(run)

      assert approved.status == :pending_approval
      assert approved.approver_id == bot.id
      assert approved.approved_at
      assert approved.approval_result.result == :approved
      assert approved.approval_result.reason == "safe apply"
    end

    test "cancels a pending run when stack policy denies" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"message": "destroys are forbidden"}] if {
          some rc in input.plan.resource_changes
          "delete" in rc.change.actions
        }
        """)
      )
      stack = insert(:stack)
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run,
        stack: stack,
        status: :pending_approval,
        configuration: %{ai_approval: %{enabled: true, ignore_cancel: true, git: %{folder: "test", ref: "main"}, file: "contracts.yaml"}}
      )
      insert(:stack_state, run: run, plan: "terraform plan", plan_json: terraform_plan(
        resource_changes: [
          tf_resource_change(
            type: "aws_db_instance",
            name: "prod",
            actions: ["delete"],
            before: %{
              "engine" => "postgres",
              "identifier" => "prod-db",
              "instance_class" => "db.t3.medium"
            },
            after: nil
          )
        ]
      ))

      {:ok, cancelled} = Stacks.stack_run_approval(run)

      assert cancelled.status == :cancelled
      refute cancelled.approver_id
      assert cancelled.approval_result.result == :rejected
      assert cancelled.approval_result.reason == "destroys are forbidden"
    end

    test "defers to ai approval when policy defers and ai is configured" do
      deployment_settings(ai: %{enabled: true, provider: :openai, openai: %{access_token: "key"}})
      bot = insert(:user, bot_name: "console", roles: %{admin: true})
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        defer if {
          some rc in input.plan.resource_changes
          startswith(rc.type, "aws_iam_")
        }
        """)
      )
      repo = insert(:git_repository)
      stack = insert(:stack, repository: repo)
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run,
        stack: stack,
        repository: repo,
        status: :pending_approval,
        type: :terraform,
        configuration: %{ai_approval: %{enabled: true, git: %{folder: "test", ref: "main"}, file: "contracts.yaml"}}
      )
      insert(:stack_state, run: run, plan: "terraform plan", plan_json: terraform_plan(
        resource_changes: [
          tf_resource_change(
            type: "aws_iam_policy",
            name: "app",
            actions: ["update"],
            before: %{"policy" => ~s({"Statement":[{"Effect":"Allow","Action":"s3:GetObject","Resource":"*"}]})},
            after: %{"policy" => ~s({"Statement":[{"Effect":"Allow","Action":"s3:*","Resource":"*"}]})}
          )
        ]
      ))

      {:ok, tarball} = Tar.tarball([{"contracts.yaml", "approve safe plans"}])
      expect(Discovery, :fetch, fn ^repo, _ -> {:ok, tarball} end)
      expect(Provider, :simple_tool_call, fn _, ApproveStack ->
        {:ok, %ApproveStack{reason: "ai approved", result: :approved}}
      end)

      {:ok, approved} = Stacks.stack_run_approval(run)

      assert approved.approver_id == bot.id
      assert approved.approval_result.result == :approved
      assert approved.approval_result.reason == "ai approved"
    end

    test "leaves the run unchanged when policy defers and ai is not configured" do
      policy = insert(:policy, type: :stack, policy: stack_rego("defer if true"))
      stack = insert(:stack)
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run, stack: stack, status: :pending_approval)
      insert(:stack_state, run: run, plan: "terraform plan", plan_json: terraform_plan(resource_changes: []))

      assert :ok = Stacks.stack_run_approval(run)
      reloaded = refetch(run)
      assert reloaded.status == :pending_approval
      refute reloaded.approver_id
      refute reloaded.approval_result
    end

    test "falls through to ai when no stack policies are present" do
      deployment_settings(ai: %{enabled: true, provider: :openai, openai: %{access_token: "key"}})
      bot = insert(:user, bot_name: "console", roles: %{admin: true})
      repo = insert(:git_repository)
      run = insert(:stack_run,
        repository: repo,
        status: :pending_approval,
        type: :terraform,
        configuration: %{ai_approval: %{enabled: true, git: %{folder: "test", ref: "main"}, file: "contracts.yaml"}}
      )
      insert(:stack_state, run: run, plan: "terraform plan")

      {:ok, tarball} = Tar.tarball([{"contracts.yaml", "approve safe plans"}])
      expect(Discovery, :fetch, fn ^repo, _ -> {:ok, tarball} end)
      expect(Provider, :simple_tool_call, fn _, ApproveStack ->
        {:ok, %ApproveStack{reason: "ai approved", result: :approved}}
      end)

      {:ok, approved} = Stacks.stack_run_approval(run)

      assert approved.approver_id == bot.id
      assert approved.approval_result.result == :approved
      assert approved.approval_result.reason == "ai approved"
    end

    test "cancels destroy runs when policy matches run_type" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"message": "destroy runs require review"}] if {
          input.run_type == "destroy"
        }
        """)
      )
      stack = insert(:stack)
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run, stack: stack, status: :pending_approval, destroy: true)
      insert(:stack_state, run: run, plan: "terraform plan", plan_json: terraform_plan(
        resource_changes: [
          tf_resource_change(
            type: "aws_instance",
            name: "web",
            actions: ["delete"],
            before: %{"instance_type" => "t3.micro"},
            after: nil
          )
        ]
      ))

      {:ok, cancelled} = Stacks.stack_run_approval(run)

      assert cancelled.status == :cancelled
      assert cancelled.approval_result.result == :rejected
      assert cancelled.approval_result.reason == "destroy runs require review"
    end

    test "does nothing when neither policies nor ai approval are configured" do
      run = insert(:stack_run, status: :pending_approval)

      assert :ok = Stacks.stack_run_approval(run)
      assert refetch(run).status == :pending_approval
    end

    test "does nothing when the run is not pending approval" do
      policy = insert(:policy, type: :stack, policy: stack_rego("approve[{\"reason\": \"safe\"}] if true"))
      stack = insert(:stack)
      insert(:stack_policy, stack: stack, policy: policy)
      run = insert(:stack_run, stack: stack, status: :pending)

      assert :ok = Stacks.stack_run_approval(run)
    end

    test "ignores run-stage policies during approval" do
      policy = insert(:policy,
        type: :stack,
        policy: stack_rego("""
        deny[{"msg": "blocked"}] if true
        """)
      )
      stack = insert(:stack)
      insert(:stack_policy, stack: stack, policy: policy, type: :run)
      run = insert(:stack_run, stack: stack, status: :pending_approval)
      insert(:stack_state, run: run, plan: "terraform plan", plan_json: terraform_plan(resource_changes: []))

      assert :ok = Stacks.stack_run_approval(run)
      assert refetch(run).status == :pending_approval
    end
  end

  defp stack_rego(body) do
    """
    package plrl.stack

    sample := 0

    #{body}
    """
  end

  defp terraform_plan(opts) do
    %{
      "format_version" => "1.2",
      "terraform_version" => "1.9.8",
      "applyable" => true,
      "complete" => true,
      "errored" => false,
      "resource_changes" => Keyword.get(opts, :resource_changes, []),
      "deferred_changes" => Keyword.get(opts, :deferred_changes, []),
      "output_changes" => %{}
    }
  end

  defp tf_resource_change(attrs) do
    type = Keyword.fetch!(attrs, :type)
    name = Keyword.fetch!(attrs, :name)

    %{
      "address" => Keyword.get(attrs, :address, "#{type}.#{name}"),
      "mode" => "managed",
      "type" => type,
      "name" => name,
      "provider_name" => Keyword.get(attrs, :provider_name, "registry.terraform.io/hashicorp/aws"),
      "change" => %{
        "actions" => Keyword.fetch!(attrs, :actions),
        "before" => Keyword.get(attrs, :before),
        "after" => Keyword.get(attrs, :after),
        "after_unknown" => Keyword.get(attrs, :after_unknown, %{}),
        "before_sensitive" => false,
        "after_sensitive" => false
      }
    }
  end
end
