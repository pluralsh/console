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

  describe "collector" do
    test "it batches events and delivers them on flush" do
      sink = %DeploymentSettings.Siem.Sink{
        name: "splunk", provider: :splunk, enabled: true,
        splunk: %DeploymentSettings.Siem.Splunk{endpoint: "https://s.example.com", token: "t"}
      }
      stub(Siem, :sinks, fn -> [sink] end)
      test = self()
      expect(Console.Siem.Sink, :deliver, fn ^sink, events -> send(test, {:delivered, length(events)}); :ok end)

      {:ok, pid} = Collector.start()
      event = Console.Siem.Event.new(category: :api, type: :service, action: :create)
      Collector.submit(pid, {"splunk", event})
      Collector.submit(pid, {"splunk", event})

      send(pid, :flush)
      assert_receive {:delivered, 2}
    end
  end
end
