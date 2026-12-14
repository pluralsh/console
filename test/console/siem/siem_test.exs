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

  # delivery runs in a task, so tests wait for it to land instead of assuming `:flush` is synchronous
  defp wait_until(fun, tries \\ 100) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("condition never became true")
      true -> Process.sleep(10); wait_until(fun, tries - 1)
    end
  end

  defp settled(pid), do: wait_until(fn -> :sys.get_state(pid).inflight == nil end)

  # a collector that's stopped when the test ends, so none is left behind with a timer that would fire against a
  # sandbox that's gone
  defp collector() do
    {:ok, pid} = Collector.start()
    # killed rather than stopped, so its terminate doesn't try a final delivery once the test's stubs are gone
    on_exit(fn -> Process.exit(pid, :kill) end)
    pid
  end

  describe "collector" do
    test "it batches events and delivers them on flush" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      expect(Console.Siem.Sink, :deliver, fn ^sink, events, _ -> send(test, {:delivered, length(events)}); :ok end)

      pid = collector()
      Collector.submit(pid, {"splunk", event()})
      Collector.submit(pid, {"splunk", event()})

      send(pid, :flush)
      assert_receive {:delivered, 2}
    end

    test "events are delivered oldest first" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ -> send(test, {:order, Enum.map(events, & &1.action)}); :ok end)

      pid = collector()
      Enum.each([:one, :two, :three], & Collector.submit(pid, {"splunk", Console.Siem.Event.new(category: :api, type: :x, action: &1)}))
      send(pid, :flush)

      assert_receive {:order, [:one, :two, :three]}
    end

    test "it stays alive after a flush and delivers events submitted afterwards" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ -> send(test, {:delivered, length(events)}); :ok end)

      pid = collector()
      Collector.submit(pid, {"splunk", event()})
      send(pid, :flush)
      assert_receive {:delivered, 1}
      settled(pid)

      assert Process.alive?(pid)
      Collector.submit(pid, {"splunk", event()})
      send(pid, :flush)
      assert_receive {:delivered, 1}
    end

    test "a slow delivery never blocks submit, and events arriving meanwhile are kept for the next batch" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ ->
        send(test, {:delivering, Enum.map(events, & &1.action), self()})
        receive do :go -> :ok end
      end)

      pid = collector()
      Collector.submit(pid, {"splunk", Console.Siem.Event.new(category: :api, type: :x, action: :first)})
      send(pid, :flush)
      assert_receive {:delivering, [:first], deliverer}

      # the collector is free while the sink is hung, a call well inside its timeout returns right away
      assert :ok = GenServer.call(pid, {:submit, {"splunk", Console.Siem.Event.new(category: :api, type: :x, action: :second)}}, 200)
      # and a flush meanwhile doesn't start a second, overlapping delivery
      send(pid, :flush)
      refute_receive {:delivering, _, _}, 100

      send(deliverer, :go)
      settled(pid)
      send(pid, :flush)
      assert_receive {:delivering, [:second], deliverer2}
      send(deliverer2, :go)
    end

    test "it only stops once idle with nothing pending or in flight" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      stub(Console.Siem.Sink, :deliver, fn _, _, _ -> :ok end)

      pid = collector()
      Collector.submit(pid, {"splunk", event()})

      # events pending: an idle check is ignored
      send(pid, :idle)
      assert Process.alive?(pid)

      send(pid, :flush)
      settled(pid)
      ref = Process.monitor(pid)
      send(pid, :idle)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    @tag :capture_log
    test "failed deliveries retry on one timer and pause size triggered flushes" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, _ -> send(test, {:attempt, length(events)}); {:error, "down"} end)

      pid = collector()
      Enum.each(1..505, fn _ -> Collector.submit(pid, {"splunk", event()}) end)

      # the 500th event triggers one attempt, and the rest don't each retry the whole batch
      assert_receive {:attempt, 500}
      wait_until(fn -> :sys.get_state(pid).retrying end)
      refute_receive {:attempt, _}, 200

      state = :sys.get_state(pid)
      assert state.count == 505 and length(state.events) == 505
      assert is_reference(state.timer)
    end

    test "it traps exits and delivers what it has on shutdown with a bounded timeout" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, opts -> send(test, {:final, length(events), opts}); :ok end)

      pid = collector()
      assert {:trap_exit, true} = Process.info(pid, :trap_exit)

      Collector.submit(pid, {"splunk", event()})
      GenServer.stop(pid, :shutdown)

      assert_receive {:final, 1, opts}
      assert is_integer(opts[:receive_timeout]) and opts[:receive_timeout] <= 5_000
    end

    test "on shutdown an in flight delivery that lands isn't sent twice" do
      sink = sink()
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      stub(Console.Siem.Sink, :deliver, fn _, events, opts ->
        send(test, {:deliver, length(events), opts, self()})
        if opts == [], do: (receive do :go -> :ok end), else: :ok
      end)

      pid = collector()
      Collector.submit(pid, {"splunk", event()})
      send(pid, :flush)
      assert_receive {:deliver, 1, [], deliverer}
      Collector.submit(pid, {"splunk", event()})

      stopper = Task.async(fn -> GenServer.stop(pid, :shutdown) end)
      Process.sleep(50)
      send(deliverer, :go)
      Task.await(stopper)

      # only the event that was still pending is in the final delivery
      assert_receive {:deliver, 1, [receive_timeout: _], _}
    end
  end

  describe "#submit/1" do
    defp configure(sinks), do: insert(:deployment_settings, siem: %DeploymentSettings.Siem{enabled: true, sinks: sinks})

    test "it retries once when the collector exits as the event arrives" do
      configure([sink()])
      test = self()
      calls = :counters.new(1, [])

      stub(Console.Buffer.Orchestrator, :submit, fn _, "splunk", _ ->
        :counters.add(calls, 1, 1)
        if :counters.get(calls, 1) == 1, do: exit({:noproc, {GenServer, :call, [:collector, :submit, 5000]}}), else: (send(test, :submitted); :ok)
      end)

      assert :ok = Siem.submit(event())
      assert_received :submitted
      assert :counters.get(calls, 1) == 2
    end

    test "a timeout isn't retried, since the event may have been accepted, and it never raises into the caller" do
      configure([sink()])
      calls = :counters.new(1, [])

      stub(Console.Buffer.Orchestrator, :submit, fn _, _, _ ->
        :counters.add(calls, 1, 1)
        exit({:timeout, {GenServer, :call, [:collector, :submit, 5000]}})
      end)

      assert :ok = Siem.submit(event())
      assert :counters.get(calls, 1) == 1
    end

    test "a failing sink doesn't stop delivery to the others" do
      configure([sink(), %{sink() | name: "second"}])
      test = self()
      stub(Console.Buffer.Orchestrator, :submit, fn _, name, _ ->
        send(test, {:submitted, name})
        if name == "splunk", do: exit({:shutdown, {GenServer, :call, []}}), else: :ok
      end)

      assert :ok = Siem.submit(event())
      assert_received {:submitted, "second"}
    end
  end
end
