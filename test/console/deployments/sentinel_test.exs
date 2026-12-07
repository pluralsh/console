defmodule Console.Deployments.SentinelTest do
  use Console.DataCase, async: true
  alias Console.PubSub
  alias Console.Deployments.Sentinels
  alias Console.Schema.SentinelRunJob

  @run_event ~w(console sentinel run)a
  @job_event ~w(console sentinel run job)a

  setup do
    pid = self()
    handler = "sentinel-test-#{inspect(make_ref())}"
    :telemetry.attach_many(handler, [@run_event, @job_event], fn event, measurements, meta, _ ->
      send(pid, {:telemetry, event, measurements, meta})
    end, nil)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  describe "create_sentinel/2" do
    test "project writers can create a sentinel" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, sentinel} = Sentinels.create_sentinel(%{
        name: "test",
        checks: [%{type: :log, name: "test",configuration: %{log: %{namespace: "test", duration: "1h", query: "error"}}}],
        project_id: project.id,
      }, user)

      assert sentinel.project_id == project.id
      assert length(sentinel.checks) == 1
    end

    test "project readers cannot create a sentinel" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])

      {:error, _} = Sentinels.create_sentinel(%{
        name: "test",
        checks: [%{type: :log, name: "test", configuration: %{log: %{namespace: "test", duration: "1h", query: "error"}}}],
        project_id: project.id,
      }, user)
    end
  end

  describe "update_sentinel/3" do
    test "project writers can update a sentinel" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      {:ok, sentinel} = Sentinels.update_sentinel(%{
        name: "test",
        checks: [%{type: :log, name: "test", configuration: %{log: %{namespace: "test", duration: "1h", query: "error"}}}],
        project_id: project.id,
      }, sentinel.id, user)

      assert sentinel.name == "test"
      assert length(sentinel.checks) == 1
      assert sentinel.project_id == project.id
    end

    test "project readers cannot update a sentinel" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      {:error, _} = Sentinels.update_sentinel(%{
        name: "test",
        checks: [%{type: :log, name: "test",configuration: %{log: %{namespace: "test", duration: "1h", query: "error"}}}],
        project_id: project.id,
      }, sentinel.id, user)
    end
  end

  describe "delete_sentinel/2" do
    test "project writers can delete a sentinel" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      {:ok, deleted} = Sentinels.delete_sentinel(sentinel.id, user)

      assert deleted.id == sentinel.id
      refute refetch(sentinel)
    end

    test "project readers cannot delete a sentinel" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project)

      {:error, _} = Sentinels.delete_sentinel(sentinel.id, user)

      assert refetch(sentinel)
    end
  end

  describe "run_sentinel/2" do
    test "project writers can run a sentinel" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, checks: [
        %{type: :log, name: "test", configuration: %{log: %{namespace: "test", duration: "1h", query: "error"}}}
      ])

      {:ok, run} = Sentinels.run_sentinel(%{}, sentinel.id, user)

      assert run.sentinel_id == sentinel.id
      assert run.status == :pending
      assert length(run.checks) == 1

      assert refetch(sentinel).last_run_at
      assert_receive {:event, %PubSub.SentinelRunCreated{item: ^run}}

      {run_id, name} = {run.id, sentinel.name}
      assert_receive {:telemetry, @run_event, %{count: 1}, %{status: :pending, sentinel_run_id: ^run_id, sentinel: ^name}}
    end

    test "project readers can run a sentinel" do
      user = insert(:user)
      project = insert(:project, read_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, checks: [
        %{type: :log, name: "test", configuration: %{log: %{namespace: "test", duration: "1h", query: "error"}}}
      ])

      {:ok, run} = Sentinels.run_sentinel(%{}, sentinel.id, user)

      assert run.sentinel_id == sentinel.id
      assert run.status == :pending
      assert length(run.checks) == 1

      assert refetch(sentinel).last_run_at
      assert_receive {:event, %PubSub.SentinelRunCreated{item: ^run}}
    end

    test "it can run a sentinel with a crontab" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, crontab: "*/5 * * * *")

      {:ok, run} = Sentinels.run_sentinel(%{}, sentinel, user)

      assert run.sentinel_id == sentinel.id

      assert refetch(sentinel).next_run_at
    end

    test "non project readers cannot run a sentinel" do
      user = insert(:user)
      project = insert(:project)
      sentinel = insert(:sentinel, project: project)

      {:error, _} = Sentinels.run_sentinel(%{}, sentinel, user)

      assert refetch(sentinel)
    end

    test "it merges tag overrides into integration test checks" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      sentinel = insert(:sentinel, project: project, checks: [
        %{
          type: :integration_test,
          name: "test",
          configuration: %{
            integration_test: %{
              format: :junit,
              job: %{namespace: "test"},
              tags: %{"tier" => "dev"},
              distro: :eks
            }
          }
        }
      ])

      {:ok, run} = Sentinels.run_sentinel(%{tags: %{"tier" => "staging", "region" => "us"}}, sentinel, user)

      [check] = run.checks
      assert check.configuration.integration_test.tags == %{"tier" => "staging", "region" => "us"}

      [sentinel_check] = refetch(sentinel).checks
      assert sentinel_check.configuration.integration_test.tags == %{"tier" => "dev"}
    end
  end

  describe "#spawn_jobs/2" do
    test "it can create job runs in all matching clusters" do
      sentinel = insert(:sentinel,
        checks: [%{
          type: :integration_test,
          name: "test",
          configuration: %{
            integration_test: %{
              format: :junit,
              job: %{
                namespace: "test",
              },
              tags: %{"tier" => "dev"},
              distro: :eks
            }
          }
        }]
      )
      run = insert(:sentinel_run, sentinel: sentinel, checks: Console.mapify(sentinel.checks))
      clusters = insert_list(3, :cluster, distro: :eks, tags: [%{name: "tier", value: "dev"}])
      insert_list(2, :cluster, distro: :aks, tags: [%{name: "tier", value: "dev"}])
      insert_list(2, :cluster, distro: :eks, tags: [%{name: "tier", value: "prod"}])

      {:ok, 3} = Sentinels.spawn_jobs(run, "test")

      jobs = Repo.all(SentinelRunJob)

      assert MapSet.new(jobs, & &1.cluster_id)
             |> MapSet.equal?(MapSet.new(clusters, & &1.id))
      assert Enum.all?(jobs, & &1.sentinel_run_id == run.id)
      assert Enum.all?(jobs, & &1.job.namespace == "test")

      job_ids = MapSet.new(jobs, & &1.id)

      received_ids = for _ <- 1..3 do
        assert_receive {:event, %PubSub.SentinelRunJobCreated{item: %{id: id}}}
        id
      end

      assert MapSet.new(received_ids)
             |> MapSet.equal?(job_ids)

      {run_id, name} = {run.id, sentinel.name}
      handles = for _ <- 1..3 do
        assert_receive {:telemetry, @job_event, %{count: 1}, %{status: :pending, sentinel_run_id: ^run_id, cluster: handle, sentinel: ^name}}
        handle
      end

      assert MapSet.new(handles)
             |> MapSet.equal?(MapSet.new(clusters, & &1.handle))
    end

    test "a second spawn does not duplicate jobs for the same cluster" do
      sentinel = insert(:sentinel,
        checks: [%{
          type: :integration_test,
          name: "test",
          configuration: %{
            integration_test: %{
              format: :junit,
              tags: %{"tier" => "dev"},
              distro: :eks
            }
          }
        }]
      )
      run = insert(:sentinel_run, sentinel: sentinel, checks: Console.mapify(sentinel.checks))
      insert(:cluster, distro: :eks, tags: [%{name: "tier", value: "dev"}])

      {:ok, 1} = Sentinels.spawn_jobs(run, "test")
      {:ok, 0} = Sentinels.spawn_jobs(run, "test")

      assert Repo.aggregate(SentinelRunJob, :count) == 1
    end
  end

  describe "#update_sentinel_job/3" do
    test "clusters can update their own run jobs" do
      cluster = insert(:cluster)
      job = insert(:sentinel_run_job, cluster: cluster)

      {:ok, updated} = Sentinels.update_sentinel_job(%{status: :success}, job.id, cluster)

      assert updated.status == :success
      assert updated.id == job.id

      assert_receive {:event, %PubSub.SentinelRunJobUpdated{item: ^updated}}

      {run_id, handle, name} = {job.sentinel_run_id, cluster.handle, job.sentinel_run.sentinel.name}
      assert_receive {:telemetry, @job_event, %{count: 1}, %{status: :success, sentinel_run_id: ^run_id, cluster: ^handle, sentinel: ^name}}

      {:error, _} = Sentinels.update_sentinel_job(%{status: :success}, job.id, insert(:cluster))
    end

    test "it only counts run jobs whose status changed" do
      cluster = insert(:cluster)
      job = insert(:sentinel_run_job, cluster: cluster, status: :running)

      {:ok, _} = Sentinels.update_sentinel_job(%{output: "some logs"}, job.id, cluster)

      run_id = job.sentinel_run_id
      refute_receive {:telemetry, @job_event, _, %{sentinel_run_id: ^run_id}}
    end
  end

  describe "#autokill/0" do
    test "it can autokill stalled sentinel runs" do
      run = insert(:sentinel_run, status: :pending, inserted_at: Timex.now() |> Timex.shift(hours: -2))
      fine = insert(:sentinel_run, status: :pending)

      Sentinels.autokill()

      assert refetch(run).status == :failed
      assert refetch(fine).status == :pending

      assert_receive {:event, %PubSub.SentinelRunUpdated{item: updated}}
      assert updated.id == run.id

      {run_id, fine_id, name} = {run.id, fine.id, run.sentinel.name}
      assert_receive {:telemetry, @run_event, %{count: 1}, %{status: :failed, sentinel_run_id: ^run_id, sentinel: ^name}}
      refute_receive {:telemetry, @run_event, _, %{sentinel_run_id: ^fine_id}}
    end
  end
end
