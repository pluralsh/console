defmodule Console.Deployments.Sentinel.RunnerTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Deployments.Sentinel.Runner
  alias Console.Deployments.Sentinels
  alias Console.Schema.SentinelRunJob

  setup :set_mimic_global

  describe "#start/1" do
    @tag :skip
    test "starts a sentinel run" do
      deployment_settings(
        logging: %{
          enabled: true,
          driver: :elastic,
          elastic: es_settings(),
        },
        ai: %{enabled: true, provider: :openai, openai: %{access_token: "key"}}
      )

      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      sentinel = insert(:sentinel,
        repository: git,
        git: %{ref: "main", folder: "charts/deployment-operator"},
        checks: [
          %{
            type: :log,
            name: "log",
            rule_file: "values.yaml",
            configuration: %{
              log: %{
                query: "error",
                duration: "20s",
                namespaces: ["kube-system"]
              }
            }
          }
        ]
      )

      expect(Console.Logs.Provider, :query, fn _ ->
        {:ok, [%Console.Logs.Line{
          timestamp: DateTime.utc_now(),
          log: "error",
        }]}
      end)

      expect(Console.AI.OpenAI, :tool_call, fn _, _, _, _ ->
        {:ok, [%Console.AI.Tool{name: "sentinel_check", arguments: %{passing: true, reason: "lgtm"}}]}
      end)

      run = insert(:sentinel_run, sentinel: sentinel, checks: Console.mapify(sentinel.checks))

      {:ok, pid} = Runner.start(refetch(run), self())

      case Console.await(pid, :timer.seconds(30)) do
        :ok -> :ok
        :timeout -> flunk("timeout waiting for sentinel run to finish")
      end

      run = refetch(run)

      assert run.status == :success
      [status] = run.results

      assert status.status == :success
      assert status.reason == "lgtm"

      assert refetch(sentinel).status == :success

      assert_receive {:event, %Console.PubSub.SentinelRunUpdated{item: event_run}}
      assert event_run.id == run.id
    end

    test "a check that reads from a cluster outside of the sentinel's project fails without running" do
      theirs = insert(:cluster, project: insert(:project))
      sentinel = insert(:sentinel,
        checks: [%{type: :log, name: "log", configuration: %{log: %{cluster_id: theirs.id, namespaces: ["kube-system"], duration: "20s", query: "error"}}}]
      )
      run = insert(:sentinel_run, sentinel: sentinel, checks: Console.mapify(sentinel.checks))

      {:ok, pid} = Runner.start(refetch(run), self())

      case Console.await(pid, :timer.seconds(5)) do
        :ok -> :ok
        :timeout -> flunk("timeout waiting for sentinel run to finish")
      end

      run = refetch(run)
      assert run.status == :failed
      assert [%{name: "log", status: :failed, reason: reason}] = run.results
      assert reason =~ "outside of the sentinel's project"
    end

    test "a global sentinel's checks may read from any cluster" do
      assert :ok = Sentinels.check_scope(
        %Console.Schema.Sentinel.SentinelCheck{type: :log, name: "log", configuration: %{log: %{cluster_id: insert(:cluster, project: insert(:project)).id}}},
        insert(:sentinel, global: true)
      )
    end

    test "it can handle integration test sentinels appropriately" do
      sentinel = insert(:sentinel,
        checks: [
          %{
            type: :integration_test,
            name: "integration_test",
            tags: %{"tier" => "dev"},
            configuration: %{
              integration_test: %{
                namespace: "kube-system",
                command: "echo 'hello'",
              }
            }
          }
        ]
      )

      insert_list(2, :cluster, project: sentinel.project, tags: [%{name: "tier", value: "dev"}])
      # in another project, so never targeted
      insert(:cluster, tags: [%{name: "tier", value: "dev"}])
      run = insert(:sentinel_run, sentinel: sentinel, checks: Console.mapify(sentinel.checks))

      test_pid = self()
      handler = "runner-test-#{inspect(make_ref())}"
      :telemetry.attach_many(handler, [~w(console sentinel run)a, ~w(console sentinel run job)a], fn event, measurements, meta, _ ->
        send(test_pid, {:telemetry, event, measurements, meta})
      end, nil)
      on_exit(fn -> :telemetry.detach(handler) end)

      {:ok, pid} = Runner.start(refetch(run))

      %Runner.State{checks: checks} = :sys.get_state(pid)
      [job_pid] = Map.keys(checks)
      :sys.get_state(job_pid)

      SentinelRunJob.for_sentinel_run(run.id)
      |> Console.Repo.all()
      |> Console.Repo.preload(:cluster)
      |> Enum.each(fn job ->
        assert {:ok, _} = Sentinels.update_sentinel_job(%{status: :success}, job.id, job.cluster)
        assert_receive {:event, %Console.PubSub.SentinelRunJobUpdated{} = event}
        Console.PubSub.Recurse.process(event)
      end)

      case Console.await(pid, :timer.seconds(5)) do
        :ok -> :ok
        :timeout -> flunk("timeout waiting for sentinel run to finish")
      end

      run = refetch(run)
      assert run.status == :success
      [status] = run.results

      assert status.status == :success
      assert status.job_count        == 2
      assert status.successful_count == 2
      assert status.failed_count     == 0

      name = sentinel.name
      for status <- ~w(pending success)a, _ <- 1..2,
        do: assert_receive {:telemetry, ~w(console sentinel run job)a, %{count: 1}, %{status: ^status, cluster: _, sentinel: ^name}}
      assert_receive {:telemetry, ~w(console sentinel run)a, %{count: 1}, %{status: :success, sentinel: ^name}}
      refute_receive {:telemetry, ~w(console sentinel run)a, _, _}
    end
  end
end
