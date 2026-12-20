defmodule Console.AI.Tools.Workbench.Observability.LogOutputTest do
  use ExUnit.Case, async: true
  alias Console.AI.Tools.Workbench.Observability.LogOutput

  @t1 ~U[2026-01-01 00:00:00.123Z]
  @t2 ~U[2026-01-01 00:00:01.456Z]
  @t3 ~U[2026-01-01 00:00:02.789Z]

  describe "model_output/1" do
    test "it sends shared labels once, and groups lines by the rest in first-seen order" do
      logs = [
        %{timestamp: @t1, message: "a", labels: %{"cluster" => "prod", "pod" => "api-1"}},
        %{timestamp: @t2, message: "b", labels: %{"cluster" => "prod", "pod" => "api-2"}},
        %{timestamp: @t3, message: "c", labels: %{"cluster" => "prod", "pod" => "api-1"}}
      ]

      assert LogOutput.model_output(logs) == %{
        entry_format: "[unix_millis, message]",
        common_labels: %{"cluster" => "prod"},
        streams: [
          %{labels: %{"pod" => "api-1"}, entries: [[1_767_225_600_123, "a"], [1_767_225_602_789, "c"]]},
          %{labels: %{"pod" => "api-2"}, entries: [[1_767_225_601_456, "b"]]}
        ]
      }
    end

    test "lines that all share their labels make one stream without labels of its own" do
      logs = [
        %{timestamp: @t1, message: "a", labels: %{"app" => "api"}},
        %{timestamp: @t2, message: "b", labels: %{"app" => "api"}}
      ]

      assert %{common_labels: %{"app" => "api"}, streams: [%{entries: [_, _]} = stream]} = LogOutput.model_output(logs)
      refute Map.has_key?(stream, :labels)
    end

    test "a label only some lines have isn't common" do
      logs = [
        %{timestamp: @t1, message: "a", labels: %{"app" => "api", "level" => "error"}},
        %{timestamp: @t2, message: "b", labels: %{"app" => "api"}}
      ]

      assert %{common_labels: %{"app" => "api"}, streams: [%{labels: %{"level" => "error"}}, stream]} =
               LogOutput.model_output(logs)
      refute Map.has_key?(stream, :labels)
    end

    test "it handles no lines, missing labels and timestamps" do
      assert LogOutput.model_output([]) == %{entry_format: "[unix_millis, message]", streams: []}

      assert %{streams: [%{entries: [[nil, "a"]]}]} = out = LogOutput.model_output([%{timestamp: nil, message: "a", labels: nil}])
      refute Map.has_key?(out, :common_labels)
    end

    test "it is smaller than repeating labels on every line" do
      labels = %{"cluster" => "prod", "namespace" => "default", "app" => "api", "container" => "api"}
      logs = for i <- 1..50, do: %{timestamp: DateTime.add(@t1, i), message: "line #{i}", labels: labels}

      compact = Jason.encode!(LogOutput.model_output(logs))
      repeated = Jason.encode!(logs)
      assert byte_size(compact) * 2 < byte_size(repeated)
    end
  end
end
