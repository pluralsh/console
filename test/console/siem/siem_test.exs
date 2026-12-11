defmodule Console.SiemTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Siem
  alias Console.Buffers.Siem, as: Collector
  alias Console.Schema.DeploymentSettings

  setup :set_mimic_global

  describe "#sinks/0" do
    test "it is empty when unconfigured" do
      insert(:deployment_settings)
      refute Siem.enabled?()
    end
  end

  describe "persisted config" do
    test "sinks round trip with the token encrypted at rest" do
      settings = insert(:deployment_settings)
      {:ok, _} =
        settings
        |> DeploymentSettings.changeset(%{siem: %{enabled: true, sinks: [
          %{name: "splunk", provider: :splunk, splunk: %{endpoint: "https://s.example.com:8088", token: "hec-token"}}
        ]}})
        |> Console.Repo.update()

      assert [%{name: "splunk", splunk: %{token: "hec-token"}}] = Siem.sinks()
      assert Siem.enabled?()

      %{rows: [[raw]]} = Ecto.Adapters.SQL.query!(Console.Repo, "select siem::text from deployment_settings", [])
      refute raw =~ "hec-token"
    end
  end

  describe "settings validation" do
    test "it requires splunk config for splunk sinks and unique names" do
      cs = DeploymentSettings.Siem.changeset(%DeploymentSettings.Siem{}, %{
        enabled: true,
        sinks: [%{name: "a", provider: :splunk}, %{name: "b", provider: :splunk, splunk: %{endpoint: "nope", token: "t"}}]
      })

      refute cs.valid?
    end

    test "it rejects duplicate sink names" do
      splunk = %{endpoint: "https://splunk.example.com:8088", token: "t"}
      cs = DeploymentSettings.Siem.changeset(%DeploymentSettings.Siem{}, %{
        enabled: true,
        sinks: [%{name: "a", provider: :splunk, splunk: splunk}, %{name: "a", provider: :splunk, splunk: splunk}]
      })

      refute cs.valid?
    end

    test "only enabled sinks of an enabled config are active" do
      splunk = %DeploymentSettings.Siem.Splunk{endpoint: "https://s.example.com", token: "t"}
      on = %DeploymentSettings.Siem.Sink{name: "on", provider: :splunk, enabled: true, splunk: splunk}
      off = %{on | name: "off", enabled: false}

      assert [%{name: "on"}] = DeploymentSettings.Siem.active(%DeploymentSettings.Siem{enabled: true, sinks: [on, off]})
      assert [] == DeploymentSettings.Siem.active(%DeploymentSettings.Siem{enabled: false, sinks: [on]})
      assert [] == DeploymentSettings.Siem.active(nil)
    end
  end

  defp sink() do
    %DeploymentSettings.Siem.Sink{
      name: "splunk", provider: :splunk, enabled: true,
      splunk: %DeploymentSettings.Siem.Splunk{endpoint: "https://s.example.com", token: "t"}
    }
  end

  defp event(), do: Console.Siem.Event.new(category: :api, type: :service, action: :create)

  describe "removing sinks" do
    test "omitting sinks from a siem update removes them all" do
      settings = insert(:deployment_settings)
      splunk = %{endpoint: "https://s.example.com:8088", token: "t"}

      {:ok, settings} =
        settings
        |> DeploymentSettings.changeset(%{siem: %{enabled: true, sinks: [%{name: "a", provider: :splunk, splunk: splunk}]}})
        |> Console.Repo.update()

      assert [_] = settings.siem.sinks

      # the controller's generated client drops an empty list, so the key is just missing
      {:ok, settings} = settings |> DeploymentSettings.changeset(%{siem: %{enabled: true}}) |> Console.Repo.update()
      assert settings.siem.sinks == []
      assert Console.Repo.get!(DeploymentSettings, settings.id).siem.sinks == []

      # string keyed attrs behave the same
      {:ok, _} = settings |> DeploymentSettings.changeset(%{"siem" => %{"enabled" => true, "sinks" => [%{"name" => "b", "provider" => "splunk", "splunk" => %{"endpoint" => "https://s.example.com", "token" => "t"}}]}}) |> Console.Repo.update()
      {:ok, settings} = Console.Repo.get!(DeploymentSettings, settings.id) |> DeploymentSettings.changeset(%{"siem" => %{"enabled" => false}}) |> Console.Repo.update()
      assert settings.siem.sinks == []
    end
  end

  describe "collector" do
    test "it batches events and delivers them on flush" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      expect(Console.Siem.Sink, :deliver, fn ^sink, events, _ -> send(test, {:delivered, length(events)}); :ok end)

      {:ok, pid} = Collector.start()
      Collector.submit(pid, {"splunk", event()})
      Collector.submit(pid, {"splunk", event()})

      send(pid, :flush)
      assert_receive {:delivered, 2}
    end

    test "it stays alive after a flush and delivers events submitted afterwards" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ -> send(test, {:delivered, length(events)}); :ok end)

      {:ok, pid} = Collector.start()
      Collector.submit(pid, {"splunk", event()})
      send(pid, :flush)
      assert_receive {:delivered, 1}

      assert Process.alive?(pid)
      Collector.submit(pid, {"splunk", event()})
      send(pid, :flush)
      assert_receive {:delivered, 1}
    end

    test "events submitted while a delivery is in flight are kept for the next flush" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ ->
        send(test, {:delivering, length(events), self()})
        receive do :go -> :ok end
        send(test, {:delivered, length(events)})
        :ok
      end)

      {:ok, pid} = Collector.start()
      Collector.submit(pid, {"splunk", event()})
      send(pid, :flush)
      assert_receive {:delivering, 1, deliverer}

      # arrives while the collector is busy delivering
      task = Task.async(fn -> Collector.submit(pid, {"splunk", event()}) end)
      send(deliverer, :go)
      assert_receive {:delivered, 1}
      assert :ok = Task.await(task)

      send(pid, :flush)
      assert_receive {:delivering, 1, deliverer2}
      send(deliverer2, :go)
      assert_receive {:delivered, 1}
    end

    test "it only stops once idle with an empty mailbox" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      stub(Console.Siem.Sink, :deliver, fn _, _, _ -> :ok end)

      {:ok, pid} = Collector.start()
      Collector.submit(pid, {"splunk", event()})

      # events pending: an idle check is ignored
      send(pid, :idle)
      assert Process.alive?(pid)

      send(pid, :flush)
      ref = Process.monitor(pid)
      send(pid, :idle)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    test "failed deliveries retry on one timer and pause size triggered flushes" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ -> send(test, {:attempt, length(events)}); {:error, "down"} end)

      {:ok, pid} = Collector.start()
      Enum.each(1..505, fn _ -> Collector.submit(pid, {"splunk", event()}) end)

      # the 500th event triggers one attempt, and the rest don't each retry the whole batch
      assert_receive {:attempt, 500}
      refute_receive {:attempt, _}, 200

      state = :sys.get_state(pid)
      assert state.retrying and state.count == 505
      assert is_reference(state.timer)
    end

    test "it traps exits and delivers what it has on shutdown with a bounded timeout" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, opts -> send(test, {:final, length(events), opts}); :ok end)

      {:ok, pid} = Collector.start()
      assert {:trap_exit, true} = Process.info(pid, :trap_exit)

      Collector.submit(pid, {"splunk", event()})
      GenServer.stop(pid, :shutdown)

      assert_receive {:final, 1, opts}
      assert is_integer(opts[:receive_timeout]) and opts[:receive_timeout] <= 5_000
    end
  end

  describe "#submit/1" do
    test "it retries once when the collector exits as the event arrives" do
      insert(:deployment_settings, siem: %DeploymentSettings.Siem{enabled: true, sinks: [sink()]})
      test = self()
      calls = :counters.new(1, [])

      stub(Console.Buffer.Orchestrator, :submit, fn _, "splunk", _ ->
        :counters.add(calls, 1, 1)
        if :counters.get(calls, 1) == 1, do: exit(:noproc), else: (send(test, :submitted); :ok)
      end)

      assert :ok = Siem.submit(event())
      assert_received :submitted
      assert :counters.get(calls, 1) == 2
    end
  end
end
