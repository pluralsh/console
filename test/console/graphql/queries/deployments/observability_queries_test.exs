defmodule Console.GraphQl.Deployments.ObservabilityQueriesTest do
  use Console.DataCase, async: true
  use Mimic

  alias CloudQuery.Client
  alias Toolquery.ToolQuery.Stub
  alias Toolquery.{
    LogEntry,
    LogsQueryOutput,
    MetricSample,
    MetricSeries,
    MetricsLabelSearchOutput,
    MetricsLabelSearchResult,
    MetricsSeriesOutput,
    TraceSpan,
    TracesQueryOutput
  }
  alias Console.Schema.Dashboard

  describe "observabilityProvider" do
    test "it can fetch a provider" do
      provider = insert(:observability_provider)

      {:ok, %{data: %{"observabilityProvider" => found}}} = run_query("""
        query Provider($id: ID!) {
          observabilityProvider(id: $id) { id name type }
        }
      """, %{"id" => provider.id}, %{current_user: insert(:user)})

      assert found["id"] == provider.id
      assert found["type"] == "DATADOG"
      assert found["name"] == provider.name
    end
  end

  describe "observabilityProviders" do
    test "it can list providers" do
      providers = insert_list(3, :observability_provider)

      {:ok, %{data: %{"observabilityProviders" => found}}} = run_query("""
        query {
          observabilityProviders(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: insert(:user)})

      assert from_connection(found)
             |> ids_equal(providers)
    end
  end

  describe "observabilityWebhooks" do
    test "it lists only observability webhooks accessible to the current user" do
      user = insert(:user)
      allowed = insert(:observability_webhook, read_bindings: [%{user_id: user.id}])
      _denied = insert(:observability_webhook)

      {:ok, %{data: %{"observabilityWebhooks" => found}}} = run_query("""
        query {
          observabilityWebhooks(first: 5) {
            edges { node { id } }
          }
        }
      """, %{}, %{current_user: user})

      assert from_connection(found)
             |> ids_equal([allowed])
    end
  end

  describe "alert" do
    test "it can fetch an alert by id along with its parents" do
      user      = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      service   = insert(:service)
      alert     = insert(:alert, workbench: workbench, service: service)

      {:ok, %{data: %{"alert" => found}}} = run_query("""
        query Alert($id: ID!) {
          alert(id: $id) {
            id
            title
            workbench { id }
            serviceDeployment { id }
          }
        }
      """, %{"id" => alert.id}, %{current_user: user})

      assert found["id"] == alert.id
      assert found["title"] == alert.title
      assert found["workbench"]["id"] == workbench.id
      assert found["serviceDeployment"]["id"] == service.id
    end

    test "it returns saved timeseries points as unix seconds" do
      user      = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      ts        = ~U[2026-12-01 10:00:00.123456Z]
      alert     = insert(:alert,
        workbench: workbench,
        timeseries: %{threshold: 5.0, metrics: [%{timestamp: ts, value: 7.5}]}
      )

      {:ok, %{data: %{"alert" => found}}} = run_query("""
        query Alert($id: ID!) {
          alert(id: $id) {
            timeseries { threshold metrics { timestamp value } }
          }
        }
      """, %{"id" => alert.id}, %{current_user: user})

      assert found["timeseries"]["threshold"] == 5.0
      [point] = found["timeseries"]["metrics"]
      assert point["timestamp"] == to_string(DateTime.to_unix(ts))
      assert point["value"] == "7.5"
    end

    test "it can fetch an alert readable through its flow" do
      user  = insert(:user)
      flow  = insert(:flow, read_bindings: [%{user_id: user.id}])
      alert = insert(:alert, flow: flow)

      {:ok, %{data: %{"alert" => found}}} = run_query("""
        query Alert($id: ID!) {
          alert(id: $id) { id flow { id } }
        }
      """, %{"id" => alert.id}, %{current_user: user})

      assert found["id"] == alert.id
      assert found["flow"]["id"] == flow.id
    end

    test "it lists only the parents the user can read" do
      user      = insert(:user)
      service   = insert(:service, read_bindings: [%{user_id: user.id}])
      alert     = insert(:alert, workbench: insert(:workbench), service: service, cluster: service.cluster)

      {:ok, %{data: %{"alert" => found}}} = run_query("""
        query Alert($id: ID!) {
          alert(id: $id) { id readableParents }
        }
      """, %{"id" => alert.id}, %{current_user: user})

      assert found["readableParents"] == ["SERVICE"]
    end

    test "users without access to any parent cannot fetch an alert" do
      alert = insert(:alert, service: insert(:service), workbench: insert(:workbench))

      {:ok, %{errors: [_ | _]}} = run_query("""
        query Alert($id: ID!) {
          alert(id: $id) { id }
        }
      """, %{"id" => alert.id}, %{current_user: insert(:user)})
    end

    test "alerts without a parent are not readable" do
      alert = insert(:alert)

      {:ok, %{errors: [_ | _]}} = run_query("""
        query Alert($id: ID!) {
          alert(id: $id) { id }
        }
      """, %{"id" => alert.id}, %{current_user: insert(:user)})
    end
  end

  describe "monitor" do
    test "it can fetch a monitor by id" do
      monitor = insert(:monitor)

      {:ok, %{data: %{"monitor" => found}}} = run_query("""
        query Monitor($id: ID!) {
          monitor(id: $id) {
            id
            name
            threshold {
              aggregate
              value
            }
          }
        }
      """, %{"id" => monitor.id}, %{current_user: admin_user()})

      assert found["id"] == monitor.id
      assert found["name"] == monitor.name
      assert found["threshold"]["aggregate"] == "MAX"
      assert found["threshold"]["value"] == 1.0
    end

    test "it can preview live threshold timeseries for a monitor" do
      monitor =
        insert(:monitor,
          threshold: %{aggregate: :max, value: 2.0},
          query: %{log: %{query: "error", bucket_size: "5m", duration: "10m", facets: []}}
        )

      ts = DateTime.utc_now() |> DateTime.truncate(:second)
      expect(Console.Logs.Provider, :aggregate, fn _query ->
        {:ok, [%Console.Logs.AggregationBucket{count: 3.5, timestamp: ts}]}
      end)

      {:ok, %{data: %{"monitor" => found}}} = run_query("""
        query Monitor($id: ID!) {
          monitor(id: $id) {
            id
            preview {
              threshold
              metrics { timestamp value }
            }
          }
        }
      """, %{"id" => monitor.id}, %{current_user: admin_user()})

      assert found["id"] == monitor.id
      assert found["preview"]["threshold"] == 2.0
      assert [point] = found["preview"]["metrics"]
      # :long serializes as a string over the wire
      assert point["timestamp"] == to_string(DateTime.to_unix(ts))
      assert point["value"] == "3.5"
    end

    test "a workbench member can preview a service-less monitor" do
      user = insert(:user)
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])
      monitor =
        insert(:monitor,
          service: nil,
          workbench: workbench,
          threshold: %{aggregate: :max, value: 2.0},
          query: %{log: %{query: "error", bucket_size: "5m", duration: "10m", facets: []}}
        )

      expect(Console.Logs.Provider, :aggregate, fn _query ->
        {:ok, [%Console.Logs.AggregationBucket{count: 1.0, timestamp: DateTime.utc_now()}]}
      end)

      {:ok, %{data: %{"monitor" => found}}} = run_query("""
        query Monitor($id: ID!) {
          monitor(id: $id) {
            id
            preview { threshold metrics { timestamp value } }
          }
        }
      """, %{"id" => monitor.id}, %{current_user: user})

      assert found["id"] == monitor.id
      assert found["preview"]["threshold"] == 2.0
    end

    test "a user without access cannot fetch or preview a monitor" do
      monitor = insert(:monitor, service: nil, workbench: insert(:workbench))

      {:ok, %{errors: [_ | _], data: %{"monitor" => nil}}} = run_query("""
        query Monitor($id: ID!) {
          monitor(id: $id) {
            id
            preview { threshold metrics { timestamp value } }
          }
        }
      """, %{"id" => monitor.id}, %{current_user: insert(:user)})
    end
  end

  describe "serviceDeployment monitors" do
    test "it can search monitors by name" do
      service = insert(:service)
      m1 = insert(:monitor, name: "cpu-high", service: service)
      _m2 = insert(:monitor, name: "mem-high", service: service)

      {:ok, %{data: %{"serviceDeployment" => %{"monitors" => found}}}} = run_query("""
        query Monitors($id: ID!, $q: String) {
          serviceDeployment(id: $id) {
            monitors(first: 10, q: $q) {
              edges { node { id name } }
            }
          }
        }
      """, %{"id" => service.id, "q" => "cpu"}, %{current_user: admin_user()})

      monitors = from_connection(found)
      assert length(monitors) == 1
      assert hd(monitors)["id"] == m1.id
    end
  end

  describe "workbenchDashboard" do
    test "it can fetch a dashboard by id" do
      tool = insert(:workbench_tool, name: "prometheus", tool: :prometheus)
      dashboard = build(:dashboard)
      graphs = Enum.map(dashboard.graphs, &%{&1 | tool_id: tool.id})
      dashboard = insert(:dashboard, graphs: graphs)

      {:ok, %{data: %{"workbenchDashboard" => found}}} =
        run_query(
          """
          query Dashboard($id: ID!) {
            workbenchDashboard(id: $id) {
              id
              name
              graphs {
                identifier
                toolId
                workbenchTool { id name tool }
                datasource { type tool input }
              }
            }
          }
          """,
          %{"id" => dashboard.id},
          %{current_user: admin_user()}
        )

      assert found["id"] == dashboard.id
      assert found["name"] == dashboard.name
      assert [graph] = found["graphs"]
      assert graph["datasource"]["type"] == "METRICS"
      assert graph["toolId"] == tool.id
      assert graph["workbenchTool"] == %{
               "id" => tool.id,
               "name" => tool.name,
               "tool" => "PROMETHEUS"
             }
    end
  end

  describe "workbench dashboards" do
    test "it lists dashboards through their workbench" do
      workbench = insert(:workbench)
      dashboards = insert_list(2, :dashboard, workbench: workbench)
      _other = insert(:dashboard)

      {:ok, %{data: %{"workbench" => %{"workbenchDashboards" => found}}}} =
        run_query(
          """
          query Workbench($id: ID!) {
            workbench(id: $id) {
              workbenchDashboards(first: 5) {
                edges { node { id name } }
              }
            }
          }
          """,
          %{"id" => workbench.id},
          %{current_user: admin_user()}
        )

      assert found
             |> from_connection()
             |> ids_equal(dashboards)
    end
  end

  describe "workbench monitoring" do
    @monitoring_query """
    query Monitoring($id: ID!, $q: String, $first: Int!, $after: String) {
      workbench(id: $id) {
        monitors(q: $q, first: $first, after: $after) {
          pageInfo { hasNextPage endCursor }
          edges { node { id name } }
        }
        workbenchDashboards(q: $q, first: $first) {
          edges { node { id name } }
        }
      }
    }
    """

    test "searches and paginates monitors within the workbench" do
      workbench = insert(:workbench)
      second = insert(:monitor, name: "cpu-b", service: nil, workbench: workbench)
      first = insert(:monitor, name: "cpu-a", service: nil, workbench: workbench)
      insert(:monitor, name: "memory", service: nil, workbench: workbench)
      insert(:monitor, name: "cpu-other", service: nil, workbench: insert(:workbench))
      dashboard = insert(:dashboard, name: "cpu-dashboard", workbench: workbench)
      insert(:dashboard, name: "memory-dashboard", workbench: workbench)
      insert(:dashboard, name: "cpu-other")

      vars = %{"id" => workbench.id, "q" => "cpu", "first" => 1}
      {:ok, %{data: %{"workbench" => found}}} =
        run_query(@monitoring_query, vars, %{current_user: admin_user()})

      assert ids_equal(from_connection(found["monitors"]), [first])
      assert ids_equal(from_connection(found["workbenchDashboards"]), [dashboard])
      assert found["monitors"]["pageInfo"]["hasNextPage"]

      vars = Map.put(vars, "after", found["monitors"]["pageInfo"]["endCursor"])
      {:ok, %{data: %{"workbench" => next}}} =
        run_query(@monitoring_query, vars, %{current_user: admin_user()})

      assert ids_equal(from_connection(next["monitors"]), [second])
      refute next["monitors"]["pageInfo"]["hasNextPage"]
    end

    test "does not expose monitoring for an inaccessible workbench" do
      workbench = insert(:workbench)
      insert(:monitor, service: nil, workbench: workbench)
      insert(:dashboard, workbench: workbench)

      {:ok, %{errors: [_ | _], data: %{"workbench" => nil}}} =
        run_query(@monitoring_query, %{"id" => workbench.id, "first" => 10}, %{current_user: insert(:user)})
    end

    test "returns empty connections when no names match" do
      workbench = insert(:workbench)
      insert(:monitor, service: nil, workbench: workbench)
      insert(:dashboard, workbench: workbench)

      {:ok, %{data: %{"workbench" => found}}} =
        run_query(@monitoring_query, %{"id" => workbench.id, "q" => "absent", "first" => 10}, %{current_user: admin_user()})

      assert from_connection(found["monitors"]) == []
      assert from_connection(found["workbenchDashboards"]) == []
    end

    test "lists only jobs triggered by the selected monitor in this workbench" do
      workbench = insert(:workbench)
      monitor = insert(:monitor, service: nil, workbench: workbench)
      alert = insert(:alert, monitor: monitor, workbench: workbench)
      job = insert(:workbench_job, workbench: workbench, alert: alert)
      insert(:workbench_job, alert: alert)
      insert(:workbench_job, workbench: workbench)
      insert(:workbench_job, workbench: workbench, alert: insert(:alert))

      {:ok, %{data: %{"workbench" => %{"runs" => found}}}} = run_query("""
        query MonitorJobs($id: ID!, $monitorId: ID!) {
          workbench(id: $id) {
            runs(monitorId: $monitorId, first: 10) {
              edges { node { id } }
            }
          }
        }
      """, %{"id" => workbench.id, "monitorId" => monitor.id}, %{current_user: admin_user()})

      assert ids_equal(from_connection(found), [job])
    end
  end

  describe "dashboard datasource fields" do
    test "fetches graph metrics and input labels with substituted variables and time ranges" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "prom",
          tool: :prometheus,
          categories: [:metrics],
          configuration: %{
            prometheus: %{url: "https://prom.example.com", token: "token", tenant_id: nil}
          }
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          graphs: [
            %Dashboard.Graph{
              identifier: "requests",
              type: :timeseries,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :metrics,
                tool: "workbench_observability_metrics_prom",
                input: %{
                  "query" => "sum(rate(http_requests_total{namespace=\"${namespace}\"}[5m]))",
                  "step" => "30s"
                }
              }
            }
          ],
          inputs: [
            %Dashboard.Input{
              name: "namespace",
              type: :select,
              datasource: %Dashboard.Datasource{
                type: :labels,
                tool: "workbench_observability_metric_label_search_prom",
                input: %{"metric" => "kube_pod_info", "label" => "${label}"}
              }
            }
          ]
        )

      start_at = ~U[2026-09-07 21:00:00Z]
      end_at = ~U[2026-09-07 22:00:00Z]

      expect(Client, :connect, 2, fn -> {:ok, :mock_conn} end)

      expect(Stub, :metrics_series, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.seconds(30)
        assert input.query == "sum(rate(http_requests_total{namespace=\"production\"}[5m]))"
        assert input.step == "30s"
        assert DateTime.compare(Google.Protobuf.to_datetime(input.range.start), start_at) == :eq
        assert DateTime.compare(Google.Protobuf.to_datetime(input.range.end), end_at) == :eq

        {:ok,
         %MetricsSeriesOutput{
           series: [
             %MetricSeries{
               name: "http_requests_total",
               labels: %{"namespace" => "production"},
               samples: [
                 %MetricSample{timestamp: Google.Protobuf.from_datetime(DateTime.add(end_at, -30)), value: 41.5},
                 %MetricSample{timestamp: Google.Protobuf.from_datetime(end_at), value: 42.0},
                 %MetricSample{timestamp: Google.Protobuf.from_datetime(end_at), value: :nan}
               ]
             },
             %MetricSeries{
               name: "http_requests_total",
               labels: %{"namespace" => "staging"},
               samples: [%MetricSample{timestamp: Google.Protobuf.from_datetime(end_at), value: :infinity}]
             }
           ]
         }}
      end)

      expect(Stub, :metrics_label_search, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.seconds(30)
        assert input.metric == "kube_pod_info"
        assert input.label == "namespace"
        assert DateTime.compare(Google.Protobuf.to_datetime(input.range.start), start_at) == :eq
        assert DateTime.compare(Google.Protobuf.to_datetime(input.range.end), end_at) == :eq

        {:ok,
         %MetricsLabelSearchOutput{
           results: [
             %MetricsLabelSearchResult{name: "production"},
             %MetricsLabelSearchResult{name: "staging"}
           ]
         }}
      end)

      {:ok, %{data: %{"workbenchDashboard" => found}}} =
        run_query(
          """
          query Dashboard($id: ID!, $input: Json!, $timeRange: DashboardTimeRangeAttributes!) {
            workbenchDashboard(id: $id) {
              graphData: graph(identifier: "requests", input: $input, timeRange: $timeRange) {
                series { name metric values { timestamp value } }
                metrics { timestamp name value labels }
                logs { timestamp message labels }
                traces { traceId spanId name }
              }
              inputValues: input(identifier: "namespace", input: $input, timeRange: $timeRange)
            }
          }
          """,
          %{
            "id" => dashboard.id,
            "input" => Jason.encode!(%{"namespace" => "production", "label" => "namespace"}),
            "timeRange" => %{
              "start" => DateTime.to_iso8601(start_at),
              "end" => DateTime.to_iso8601(end_at)
            }
          },
          %{current_user: admin_user()}
        )

      assert [series] = found["graphData"]["series"]
      assert series["name"] == "http_requests_total"
      assert series["metric"] == %{"namespace" => "production"}
      assert series["values"] == [
               %{"timestamp" => "#{DateTime.to_unix(end_at) - 30}", "value" => "41.5"},
               %{"timestamp" => "#{DateTime.to_unix(end_at)}", "value" => "42.0"}
             ]

      assert [_, metric] = found["graphData"]["metrics"]
      assert metric["name"] == "http_requests_total"
      assert metric["value"] == 42.0
      assert metric["labels"] == %{"namespace" => "production"}
      assert found["graphData"]["logs"] == nil
      assert found["graphData"]["traces"] == nil
      assert found["inputValues"] == ["production", "staging"]
    end

    test "formats computed metric steps per provider and omits them for dynatrace" do
      workbench = insert(:workbench)

      azure =
        insert(:workbench_tool,
          project: workbench.project,
          name: "azuremon",
          tool: :azure,
          categories: [:metrics],
          configuration: %{
            azure: %{
              subscription_id: "sub",
              tenant_id: "tenant",
              client_id: "client",
              client_secret: "secret"
            }
          }
        )

      dynatrace =
        insert(:workbench_tool,
          project: workbench.project,
          name: "dt",
          tool: :dynatrace,
          categories: [:metrics],
          configuration: %{
            dynatrace: %{url: "https://dt.example.com", platform_token: "token"}
          }
        )

      insert(:workbench_tool_association, workbench: workbench, tool: azure)
      insert(:workbench_tool_association, workbench: workbench, tool: dynatrace)

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          graphs: [
            %Dashboard.Graph{
              identifier: "azure_cpu",
              type: :timeseries,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :metrics,
                tool: "workbench_observability_metrics_azuremon",
                input: %{"query" => "azure_cpu"}
              }
            },
            %Dashboard.Graph{
              identifier: "dt_cpu",
              type: :timeseries,
              layout: %Dashboard.Graph.Layout{x: 0, y: 2, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :metrics,
                tool: "workbench_observability_metrics_dt",
                input: %{"query" => "dynatrace_cpu"}
              }
            }
          ]
        )

      start_at = ~U[2026-09-07 21:00:00Z]
      end_at = ~U[2026-09-07 22:00:00Z]

      expect(Client, :connect, 2, fn -> {:ok, :mock_conn} end)

      expect(Stub, :metrics_series, 2, fn :mock_conn, input, _opts ->
        case input.query do
          "azure_cpu" ->
            assert input.step == "PT15S"
            refute is_nil(input.range)
          "dynatrace_cpu" ->
            assert is_nil(input.step)
            assert is_nil(input.range)
        end

        {:ok, %MetricsSeriesOutput{series: []}}
      end)

      {:ok, %{data: %{"workbenchDashboard" => found}}} =
        run_query(
          """
          query Dashboard($id: ID!, $input: Json!, $timeRange: DashboardTimeRangeAttributes!) {
            workbenchDashboard(id: $id) {
              azure: graph(identifier: "azure_cpu", input: $input, timeRange: $timeRange) {
                metrics { timestamp name value labels }
              }
              dynatrace: graph(identifier: "dt_cpu", input: $input, timeRange: $timeRange) {
                metrics { timestamp name value labels }
              }
            }
          }
          """,
          %{
            "id" => dashboard.id,
            "input" => Jason.encode!(%{}),
            "timeRange" => %{
              "start" => DateTime.to_iso8601(start_at),
              "end" => DateTime.to_iso8601(end_at)
            }
          },
          %{current_user: admin_user()}
        )

      assert found["azure"]["metrics"] == []
      assert found["dynatrace"]["metrics"] == []
    end

    test "fetches typed log results for log graphs" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "loki",
          tool: :loki,
          categories: [:logs],
          configuration: %{loki: %{url: "https://loki.example.com"}}
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          graphs: [
            %Dashboard.Graph{
              identifier: "errors",
              type: :logs,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :logs,
                tool: "workbench_observability_logs_loki",
                input: %{"query" => "{namespace=\"${namespace}\"}", "limit" => 50}
              }
            }
          ]
        )

      timestamp = ~U[2026-09-07 22:00:00Z]
      expect(Client, :connect, fn -> {:ok, :mock_conn} end)

      expect(Stub, :logs, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.minutes(2)
        assert input.query == "{namespace=\"production\"}"
        assert input.limit == 50

        {:ok,
         %LogsQueryOutput{
           logs: [
             %LogEntry{
               timestamp: Google.Protobuf.from_datetime(timestamp),
               message: "request failed",
               labels: %{"namespace" => "production", "pod" => "api-0"}
             }
           ]
         }}
      end)

      {:ok, %{data: %{"workbenchDashboard" => found}}} =
        run_query(
          """
          query Dashboard($id: ID!, $input: Json!, $timeRange: DashboardTimeRangeAttributes!) {
            workbenchDashboard(id: $id) {
              graph(identifier: "errors", input: $input, timeRange: $timeRange) {
                metrics { name value }
                logs { timestamp message labels }
                traces { traceId }
              }
            }
          }
          """,
          %{
            "id" => dashboard.id,
            "input" => Jason.encode!(%{"namespace" => "production"}),
            "timeRange" => %{
              "start" => "2026-09-07T21:00:00Z",
              "end" => "2026-09-07T22:00:00Z"
            }
          },
          %{current_user: admin_user()}
        )

      assert found["graph"]["metrics"] == nil
      assert found["graph"]["traces"] == nil
      assert [log] = found["graph"]["logs"]
      assert log["message"] == "request failed"
      assert log["labels"] == %{"namespace" => "production", "pod" => "api-0"}
    end

    test "fetches typed trace results for trace graphs" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "tempo",
          tool: :tempo,
          categories: [:traces],
          configuration: %{
            tempo: %{url: "https://tempo.example.com", token: "token", tenant_id: nil}
          }
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          graphs: [
            %Dashboard.Graph{
              identifier: "checkout",
              type: :traces,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 3, h: 4},
              datasource: %Dashboard.Datasource{
                type: :traces,
                tool: "workbench_observability_traces_tempo",
                input: %{"query" => "{ service.name = \"${service}\" }", "limit" => 50}
              }
            }
          ]
        )

      start_at = ~U[2026-09-07 21:00:00Z]
      end_at = ~U[2026-09-07 22:00:00Z]
      span_end = DateTime.add(start_at, 10, :second)
      expect(Client, :connect, fn -> {:ok, :mock_conn} end)

      expect(Stub, :traces, fn :mock_conn, input, opts ->
        assert opts[:timeout] == :timer.minutes(5)
        assert input.query == "{ service.name = \"checkout\" }"
        assert input.limit == 50
        assert DateTime.compare(Google.Protobuf.to_datetime(input.range.start), start_at) == :eq
        assert DateTime.compare(Google.Protobuf.to_datetime(input.range.end), end_at) == :eq

        {:ok,
         %TracesQueryOutput{
           spans: [
             %TraceSpan{
               trace_id: "trace-1",
               span_id: "span-1",
               parent_id: "parent-1",
               name: "GET /checkout",
               service: "checkout",
               start: Google.Protobuf.from_datetime(start_at),
               end: Google.Protobuf.from_datetime(span_end),
               tags: %{"http.method" => "GET"}
             }
           ]
         }}
      end)

      {:ok, %{data: %{"workbenchDashboard" => found}}} =
        run_query(
          """
          query Dashboard($id: ID!, $input: Json!, $timeRange: DashboardTimeRangeAttributes!) {
            workbenchDashboard(id: $id) {
              graph(identifier: "checkout", input: $input, timeRange: $timeRange) {
                metrics { name value }
                logs { message }
                traces { traceId spanId parentId name service start end tags }
              }
            }
          }
          """,
          %{
            "id" => dashboard.id,
            "input" => Jason.encode!(%{"service" => "checkout"}),
            "timeRange" => %{
              "start" => DateTime.to_iso8601(start_at),
              "end" => DateTime.to_iso8601(end_at)
            }
          },
          %{current_user: admin_user()}
        )

      assert found["graph"]["metrics"] == nil
      assert found["graph"]["logs"] == nil
      assert [trace] = found["graph"]["traces"]
      assert trace["traceId"] == "trace-1"
      assert trace["spanId"] == "span-1"
      assert trace["parentId"] == "parent-1"
      assert trace["name"] == "GET /checkout"
      assert trace["service"] == "checkout"
      assert trace["start"]
      assert trace["end"]
      assert trace["tags"] == %{"http.method" => "GET"}
    end

    test "rejects dashboard queries denied by a workbench policy" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "prom",
          tool: :prometheus,
          categories: [:metrics],
          configuration: %{
            prometheus: %{url: "https://prom.example.com", token: "token", tenant_id: nil}
          }
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      policy =
        insert(:policy,
          project: workbench.project,
          policy: """
          package plrl.workbench

          sample := 0

          deny[{"message": "dashboard query blocked"}] if {
            input.tool_name == "workbench_observability_metrics_prom"
            input.tool.query == "forbidden"
          }
          """
        )

      insert(:workbench_policy,
        workbench: workbench,
        policy: policy,
        matches: %{regexes: ["^workbench_observability_metrics_prom$"]}
      )

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          graphs: [
            %Dashboard.Graph{
              identifier: "requests",
              type: :timeseries,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :metrics,
                tool: "workbench_observability_metrics_prom",
                input: %{"query" => "${query}"}
              }
            }
          ]
        )

      reject(&Client.connect/0)

      {:ok, %{errors: errors}} =
        run_query(
          """
          query Dashboard($id: ID!, $input: Json!, $timeRange: DashboardTimeRangeAttributes!) {
            workbenchDashboard(id: $id) {
              graph(identifier: "requests", input: $input, timeRange: $timeRange) {
                metrics { name value }
              }
            }
          }
          """,
          %{
            "id" => dashboard.id,
            "input" => Jason.encode!(%{"query" => "forbidden"}),
            "timeRange" => %{
              "start" => "2026-09-07T21:00:00Z",
              "end" => "2026-09-07T22:00:00Z"
            }
          },
          %{current_user: admin_user()}
        )

      assert Enum.any?(errors, &String.contains?(&1.message, "Policy denied"))
    end
  end

  describe "publicWorkbenchDashboard" do
    @graph_query """
      query PublicGraph($publicId: String!, $timeRange: DashboardTimeRangeAttributes!) {
        publicWorkbenchDashboard(publicId: $publicId) {
          graph(identifier: "errors", timeRange: $timeRange) {
            logs { message labels }
          }
        }
      }
    """

    @public_query """
      query Public($publicId: String!) {
        publicWorkbenchDashboard(publicId: $publicId) {
          name
          graphs { identifier hasDatasource }
        }
      }
    """

    test "returns a shared dashboard without a user" do
      dashboard = insert(:dashboard, public_id: Console.rand_str(32))

      {:ok, %{data: %{"publicWorkbenchDashboard" => found}}} =
        run_query(@public_query, %{"publicId" => dashboard.public_id}, %{})

      assert found["name"] == dashboard.name
      assert [%{"identifier" => "requests", "hasDatasource" => true}] = found["graphs"]
    end

    test "returns not found for unknown, unshared and deleted dashboards" do
      unshared = insert(:dashboard)
      deleted = insert(:dashboard, public_id: Console.rand_str(32))
      Console.Repo.delete(deleted)

      for id <- ["unknown", unshared.id, deleted.public_id] do
        {:ok, %{errors: [%{message: "not found"}]}} =
          run_query(@public_query, %{"publicId" => id}, %{})
      end
    end

    test "resolves public ids containing =, - and _" do
      dashboard = insert(:dashboard, public_id: "abc-_=" <> Console.rand_str(8))

      {:ok, %{data: %{"publicWorkbenchDashboard" => found}}} =
        run_query(@public_query, %{"publicId" => dashboard.public_id}, %{})

      assert found["name"] == dashboard.name
    end

    test "does not expose private fields" do
      dashboard = insert(:dashboard, public_id: Console.rand_str(32))

      for field <- ["datasource", "inputs", "workbench", "id"] do
        {:ok, %{errors: [_ | _]}} =
          run_query("""
            query Public($publicId: String!) {
              publicWorkbenchDashboard(publicId: $publicId) { #{field} }
            }
          """, %{"publicId" => dashboard.public_id}, %{})
      end
    end

    test "graph runs with input defaults" do
      workbench = insert(:workbench)

      tool =
        insert(:workbench_tool,
          project: workbench.project,
          name: "loki",
          tool: :loki,
          categories: [:logs],
          configuration: %{loki: %{url: "https://loki.example.com"}}
        )

      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          public_id: Console.rand_str(32),
          inputs: [%Dashboard.Input{name: "namespace", type: :text, default: "production"}],
          graphs: [
            %Dashboard.Graph{
              identifier: "errors",
              type: :logs,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :logs,
                tool: "workbench_observability_logs_loki",
                input: %{"query" => "{namespace=\"${namespace}\"}", "limit" => 50}
              }
            }
          ]
        )

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)

      expect(Stub, :logs, fn :mock_conn, input, _opts ->
        assert input.query == "{namespace=\"production\"}"

        {:ok,
         %LogsQueryOutput{
           logs: [
             %LogEntry{
               timestamp: Google.Protobuf.from_datetime(~U[2026-09-07 22:00:00Z]),
               message: "request failed",
               labels: %{"namespace" => "production"}
             }
           ]
         }}
      end)

      {:ok, %{data: %{"publicWorkbenchDashboard" => found}}} =
        run_query(@graph_query, %{
          "publicId" => dashboard.public_id,
          "timeRange" => %{"start" => "2026-09-07T21:00:00Z", "end" => "2026-09-07T22:00:00Z"}
        }, %{})

      assert [%{"message" => "request failed"}] = found["graph"]["logs"]
    end

    test "graph runs persisted datasources without actor policies and hides missing panels" do
      workbench = insert(:workbench)
      tool = insert(:workbench_tool,
        project: workbench.project,
        name: "loki",
        tool: :loki,
        categories: [:logs],
        configuration: %{loki: %{url: "https://loki.example.com"}}
      )
      insert(:workbench_tool_association, workbench: workbench, tool: tool)
      policy = insert(:policy, project: workbench.project, policy: "package plrl.workbench\n\nsample := 0\n")
      insert(:workbench_policy,
        workbench: workbench,
        policy: policy,
        matches: %{regexes: ["^workbench_observability_logs_loki$"]}
      )

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          public_id: Console.rand_str(32),
          graphs: [
            %Dashboard.Graph{
              identifier: "errors",
              type: :logs,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{
                type: :logs,
                tool: "workbench_observability_logs_loki",
                input: %{"query" => "{app=\"public-dashboard\"}"}
              }
            }
          ]
        )

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)

      expect(Stub, :logs, fn :mock_conn, input, _opts ->
        assert input.query == "{app=\"public-dashboard\"}"

        {:ok,
         %LogsQueryOutput{
           logs: [
             %LogEntry{
               timestamp: Google.Protobuf.from_datetime(~U[2026-09-07 22:00:00Z]),
               message: "public result",
               labels: %{}
             }
           ]
         }}
      end)

      vars = %{
        "publicId" => dashboard.public_id,
        "timeRange" => %{"start" => "2026-09-07T21:00:00Z", "end" => "2026-09-07T22:00:00Z"}
      }

      {:ok, %{data: %{"publicWorkbenchDashboard" => found}}} = run_query(@graph_query, vars, %{})
      assert [%{"message" => "public result"}] = found["graph"]["logs"]

      {:ok, %{errors: [%{message: "not available on public dashboards"}]}} =
        run_query(String.replace(@graph_query, ~s("errors"), ~s("missing")), vars, %{})
    end

    test "graph hides upstream failures behind a fixed error" do
      workbench = insert(:workbench)
      tool = insert(:workbench_tool,
        project: workbench.project,
        name: "loki",
        tool: :loki,
        categories: [:logs],
        configuration: %{loki: %{url: "https://loki.example.com"}}
      )
      insert(:workbench_tool_association, workbench: workbench, tool: tool)

      dashboard =
        insert(:dashboard,
          workbench: workbench,
          public_id: Console.rand_str(32),
          graphs: [
            %Dashboard.Graph{
              identifier: "errors",
              type: :logs,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{type: :logs, tool: "workbench_observability_logs_loki", input: %{"query" => "{app=\"x\"}"}}
            }
          ]
        )

      expect(Client, :connect, fn -> {:ok, :mock_conn} end)
      expect(Stub, :logs, fn :mock_conn, _input, _opts ->
        {:error, %GRPC.RPCError{status: 2, message: "dial tcp loki.internal:3100: connection refused"}}
      end)

      {:ok, %{errors: [%{message: "failed to load data"}]}} =
        run_query(@graph_query, %{
          "publicId" => dashboard.public_id,
          "timeRange" => %{"start" => "2026-09-07T21:00:00Z", "end" => "2026-09-07T22:00:00Z"}
        }, %{})
    end

    test "graph calls are capped by query complexity" do
      dashboard = insert(:dashboard, public_id: Console.rand_str(32))
      graph_query = fn count ->
        fields =
          Enum.map_join(1..count, "\n", fn i ->
            ~s|g#{i}: graph(identifier: "requests", timeRange: $timeRange) { metrics { timestamp } }|
          end)

        """
          query PublicGraphs($publicId: String!, $timeRange: DashboardTimeRangeAttributes!) {
            publicWorkbenchDashboard(publicId: $publicId) { #{fields} }
          }
        """
      end
      opts = [
        variables: %{
          "publicId" => dashboard.public_id,
          "timeRange" => %{"start" => "2026-09-07T21:00:00Z", "end" => "2026-09-07T22:00:00Z"}
        },
        context: %{},
        analyze_complexity: true,
        max_complexity: 650
      ]

      {:ok, %{errors: errors}} = Absinthe.run(graph_query.(7), Console.GraphQl, opts)
      assert Enum.any?(errors, &(&1.message =~ "complexity"))

      {:ok, result} = Absinthe.run(graph_query.(6), Console.GraphQl, opts)
      refute Enum.any?(result[:errors] || [], &(&1.message =~ "complexity"))
    end

    test "graph rejects ranges over 30 days" do
      dashboard =
        insert(:dashboard,
          public_id: Console.rand_str(32),
          graphs: [
            %Dashboard.Graph{
              identifier: "errors",
              type: :logs,
              layout: %Dashboard.Graph.Layout{x: 0, y: 0, w: 2, h: 2},
              datasource: %Dashboard.Datasource{type: :logs, tool: "workbench_observability_logs_loki", input: %{}}
            }
          ]
        )

      {:ok, %{errors: [%{message: message}]}} =
        run_query(@graph_query, %{
          "publicId" => dashboard.public_id,
          "timeRange" => %{"start" => "2026-07-01T00:00:00Z", "end" => "2026-08-01T00:00:00Z"}
        }, %{})

      assert message == "time range cannot exceed 30 days"
    end

    test "graph is rate limited per public id" do
      dashboard = insert(:dashboard, public_id: Console.rand_str(32))
      vars = %{
        "publicId" => dashboard.public_id,
        "timeRange" => %{"start" => "2026-07-01T00:00:00Z", "end" => "2026-08-01T00:00:00Z"}
      }

      for _ <- 1..3, do: run_query(@graph_query, vars, %{})

      {:ok, %{errors: errors}} = run_query(@graph_query, vars, %{})
      assert Enum.any?(errors, &(&1.message == "rate limited"))
    end
  end
end
