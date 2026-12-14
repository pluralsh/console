defmodule Console.Siem.SplunkTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Siem.{Event, Splunk}
  alias Console.Schema.DeploymentSettings.Siem.Sink

  defp sink() do
    %Sink{
      name: "splunk",
      provider: :splunk,
      enabled: true,
      splunk: %Console.Schema.DeploymentSettings.Siem.Splunk{
        endpoint: "https://splunk.example.com:8088",
        token: "hec-token",
        index: "plural",
        source: "plural",
        source_type: "plural:audit"
      }
    }
  end

  defp event(type) do
    Event.new(category: :api, type: type, action: :create, actor: %{id: "u", email: "a@b.com"}, item: %{id: "i"})
  end

  describe "#deliver/2" do
    test "it posts hec envelopes with the splunk auth scheme" do
      expect(Req, :post, fn url, opts ->
        assert url == "https://splunk.example.com:8088/services/collector/event"
        assert opts[:headers] |> Enum.into(%{}) |> Map.get("authorization") == "Splunk hec-token"

        events = opts[:body] |> String.split("\n") |> Enum.map(&Jason.decode!/1)
        assert length(events) == 2
        assert Enum.all?(events, & &1["index"] == "plural" && &1["sourcetype"] == "plural:audit")
        assert Enum.map(events, & &1["event"]["type"]) == ["service", "cluster"]
        assert Enum.all?(events, &is_float(&1["time"]))

        {:ok, %Req.Response{status: 200, body: %{"text" => "Success", "code" => 0}}}
      end)

      assert :ok = Splunk.deliver(sink(), [event(:service), event(:cluster)])
    end

    test "it surfaces non-2xx responses" do
      expect(Req, :post, fn _, _ -> {:ok, %Req.Response{status: 403, body: %{"text" => "Invalid token"}}} end)

      assert {:error, msg} = Splunk.deliver(sink(), [event(:service)])
      assert msg =~ "403"
    end

    test "invalid utf-8 in an event is replaced, so the batch still encodes" do
      bad = Event.new(category: :kas, type: :cluster_request, action: "GET", details: %{path: "/api/v1/\xff\xfe", response_code: 200})
      body = Splunk.body(sink().splunk, [bad, event(:service)])

      events = body |> String.split("\n") |> Enum.map(&Jason.decode!/1)
      assert length(events) == 2
      assert hd(events)["event"]["details"]["path"] == "/api/v1/\uFFFD\uFFFD"
    end

    test "an event that can't be encoded is dropped without failing the batch" do
      unencodable = Event.new(category: :api, type: :service, action: :create, details: %{pid: self()})
      body = Splunk.body(sink().splunk, [unencodable, event(:cluster)])

      assert [%{"event" => %{"type" => "cluster"}}] = body |> String.split("\n") |> Enum.map(&Jason.decode!/1)
    end

    test "unicode, nils and atoms encode as expected" do
      ev = Event.new(category: :api, type: :service, action: :create, actor: %{id: "u", name: "Zoë", email: nil}, context: %{city: "Zürich"})
      assert %{"event" => %{"actor" => %{"name" => "Zoë"}, "context" => %{"city" => "Zürich"}, "action" => "create"}} =
        Jason.decode!(Splunk.body(sink().splunk, [ev]))
    end

    test "it honors a shorter timeout for the final delivery on shutdown" do
      expect(Req, :post, fn _, opts ->
        assert opts[:receive_timeout] == 4_000
        {:ok, %Req.Response{status: 200, body: %{}}}
      end)

      assert :ok = Splunk.deliver(sink(), [event(:service)], receive_timeout: 4_000)
    end

    test "an empty batch is a noop" do
      assert :ok = Splunk.deliver(sink(), [])
    end
  end
end
