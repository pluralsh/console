defmodule Console.Deployments.Observability do
  use Console.Services.Base
  use Nebulex.Caching
  import Console.Deployments.Policies
  import Console.Deployments.Observability.Metrics
  alias Console.AI.Workbench.Toolchain
  alias Console.Deployments.Observability.Monitor, as: MonitorImpl
  alias Prometheus.Client, as: PrometheusClient
  alias Console.Deployments.Settings
  alias Console.PubSub
  alias Console.Schema.{
    User,
    Alert,
    Cluster,
    Service,
    Monitor,
    Dashboard,
    Workbench,
    AlertResolution,
    DeploymentSettings,
    ObservabilityProvider,
    ObservabilityWebhook,
    ServiceComponent,
  }

  @cache Console.conf(:cache_adapter)
  @ttl :timer.minutes(30)

  @noisy_threshold 3
  @minimum_rate_window_seconds 5 * 60

  require Logger

  @type error :: Console.error
  @type provider_resp  :: {:ok, ObservabilityProvider.t} | error
  @type webhook_resp   :: {:ok, ObservabilityWebhook.t} | error
  @type monitor_resp   :: {:ok, Monitor.t} | error
  @type dashboard_resp :: {:ok, Dashboard.t} | error
  @type alert_resp     :: {:ok, Alert.t} | error

  @spec get_provider(binary) :: ObservabilityProvider.t | nil
  def get_provider(id), do: Repo.get(ObservabilityProvider, id)

  @spec get_provider(binary) :: ObservabilityProvider.t
  def get_provider!(id), do: Repo.get!(ObservabilityProvider, id)

  @spec get_provider_by_name(binary) :: ObservabilityProvider.t | nil
  def get_provider_by_name(name), do: Repo.get_by(ObservabilityProvider, name: name)

  @spec get_provider_by_name(binary) :: ObservabilityProvider.t
  def get_provider_by_name!(name), do: Repo.get_by!(ObservabilityProvider, name: name)

  @spec get_webhook(binary) :: ObservabilityWebhook.t | nil
  def get_webhook(id), do: Repo.get(ObservabilityWebhook, id)

  @spec get_webhook(binary) :: ObservabilityWebhook.t
  def get_webhook!(id), do: Repo.get!(ObservabilityWebhook, id)

  @spec get_webhook_by_name(binary) :: ObservabilityWebhook.t | nil
  def get_webhook_by_name(name), do: Repo.get_by(ObservabilityWebhook, name: name)

  @spec get_webhook_by_name(binary) :: ObservabilityWebhook.t
  def get_webhook_by_name!(name), do: Repo.get_by!(ObservabilityWebhook, name: name)

  @spec get_webhook_by_ext_id(binary) :: ObservabilityWebhook.t | nil
  @decorate cacheable(cache: @cache, key: {:obs_webhook, id}, opts: [ttl: @ttl])
  def get_webhook_by_ext_id(id), do: Repo.get_by!(ObservabilityWebhook, external_id: id)

  def get_monitor!(id), do: Repo.get!(Monitor, id)
  def get_monitor(id), do: Repo.get(Monitor, id)

  def get_dashboard!(id), do: Repo.get!(Dashboard, id)
  def get_dashboard(id), do: Repo.get(Dashboard, id)

  @spec create_dashboard(map, User.t()) :: dashboard_resp
  def create_dashboard(attrs, %User{} = user) do
    changeset = Dashboard.changeset(%Dashboard{}, attrs)

    with {:ok, changeset} <- put_dashboard_tool_ids(changeset, user),
         {:ok, changeset} <- allow(changeset, user, :write) do
      Repo.insert(changeset)
      |> notify(:create)
    end
  end

  @spec update_dashboard(map, binary, User.t()) :: dashboard_resp
  def update_dashboard(attrs, id, %User{} = user) do
    changeset = Dashboard.changeset(get_dashboard!(id), Map.drop(attrs, [:workbench_id, "workbench_id"]))

    with {:ok, changeset} <- put_dashboard_tool_ids(changeset, user),
         {:ok, changeset} <- allow(changeset, user, :write) do
      Repo.update(changeset)
      |> notify(:update)
    end
  end

  defp put_dashboard_tool_ids(%Ecto.Changeset{valid?: true} = changeset, %User{} = user) do
    dashboard = Ecto.Changeset.apply_changes(changeset)

    case Repo.preload(dashboard, :workbench) do
      %Dashboard{workbench: %Workbench{} = workbench} = dashboard ->
        with {:ok, graphs} <- resolve_graph_tool_ids(dashboard.graphs, workbench, user),
             :ok <- Toolchain.validate_all(workbench, input_tool_queries(dashboard.inputs), user) do
          {:ok, Ecto.Changeset.put_embed(changeset, :graphs, graphs)}
        end

      _ -> {:error, "dashboard workbench not found"}
    end
  end

  defp put_dashboard_tool_ids(changeset, _), do: {:ok, changeset}

  defp resolve_graph_tool_ids(graphs, %Workbench{} = workbench, %User{} = user) do
    Enum.reduce_while(graphs, {:ok, []}, fn
      %{datasource: %{type: type, tool: tool, input: input}} = graph, {:ok, graphs}
      when type in [:metrics, :logs, :traces, :labels] ->
        case Toolchain.resolve_workbench_tool(workbench, type, tool, input || %{}, user) do
          {:ok, resolved} ->
            tool_id = if resolved, do: resolved.id
            {:cont, {:ok, [%{graph | tool_id: tool_id} | graphs]}}

          {:error, _} = error ->
            {:halt, error}
        end

      graph, {:ok, graphs} ->
        {:cont, {:ok, [%{graph | tool_id: nil} | graphs]}}
    end)
    |> case do
      {:ok, graphs} -> {:ok, Enum.reverse(graphs)}
      error -> error
    end
  end

  defp input_tool_queries(inputs) do
    Enum.flat_map(inputs, fn
      %{datasource: %{type: type, tool: tool, input: input}}
      when type in [:metrics, :logs, :traces, :labels] ->
        [{type, tool, input || %{}}]

      _ -> []
    end)
  end

  @spec get_dashboard_by_public_id(binary) :: Dashboard.t | nil
  def get_dashboard_by_public_id(public_id), do: Repo.get_by(Dashboard, public_id: public_id)

  @doc "Enables or disables public sharing of a dashboard, wiping the public id on unshare"
  @spec share_dashboard(binary, boolean, User.t()) :: dashboard_resp
  def share_dashboard(id, shared, %User{} = user) do
    start_transaction()
    |> add_operation(:dashboard, fn _ ->
      Dashboard.with_lock()
      |> Repo.get!(id)
      |> allow(user, :write)
    end)
    |> add_operation(:share, fn %{dashboard: dashboard} ->
      case {shared, dashboard.public_id} do
        {true, id} when is_binary(id) -> {:ok, dashboard}
        _ ->
          dashboard
          |> Dashboard.share_changeset(if(shared, do: Console.rand_str(32)))
          |> Repo.update()
          |> notify(:update)
      end
    end)
    |> execute(extract: :share)
  end

  @spec delete_dashboard(binary, User.t()) :: dashboard_resp
  def delete_dashboard(id, %User{} = user) do
    get_dashboard!(id)
    |> allow(user, :write)
    |> when_ok(:delete)
    |> notify(:delete)
  end

  @spec get_alert!(binary) :: Alert.t | nil
  def get_alert!(id), do: Repo.get!(Alert, id)

  @doc """
  Create a new monitor, cannot be done if the user doesn't have read access to the service it belongs to
  """
  @spec create_monitor(map, User.t) :: monitor_resp
  def create_monitor(attrs, %User{id: user_id} = user) do
    %Monitor{}
    |> Monitor.changeset(
      attrs
      |> Map.put(:last_run_at, Timex.now())
      |> Map.put(:user_id, user_id)
    )
    |> allow(user, :read)
    |> when_ok(&validate_workbench(&1, nil, user))
    |> when_ok(:insert)
    |> notify(:create)
  end

  @doc """
  Update a monitor, cannot be done if the user doesn't have read access to the service it belongs to
  """
  @spec update_monitor(map, binary, User.t) :: monitor_resp
  def update_monitor(attrs, id, %User{} = user) do
    Repo.get!(Monitor, id)
    |> Monitor.changeset(attrs)
    |> allow(user, :read)
    |> when_ok(&validate_workbench(&1, &1.data.workbench_id, user))
    |> when_ok(:update)
    |> notify(:update)
  end

  # the monitor policy only falls back to the workbench without a service, but a tool-backed monitor queries through
  # the workbench's tools either way, so linking one needs read access to it
  defp validate_workbench(%Ecto.Changeset{} = cs, prev, user) do
    case Ecto.Changeset.get_field(cs, :workbench_id) do
      id when is_binary(id) and id != prev ->
        case allow(Console.Deployments.Workbenches.get_workbench!(id), scoped_to(user, :workbench, :read), :read) do
          {:ok, _} -> {:ok, cs}
          _ -> {:error, "you cannot link a monitor to a workbench you don't have access to"}
        end
      _ -> {:ok, cs}
    end
  end

  @doc """
  Delete a monitor, cannot be done if the user doesn't have read access to the service it belongs to
  """
  @spec delete_monitor(binary, User.t) :: monitor_resp
  def delete_monitor(id, %User{} = user) do
    Repo.get!(Monitor, id)
    |> allow(user, :read)
    |> when_ok(:delete)
    |> notify(:delete)
  end

  @spec mark_run(Monitor.t) :: monitor_resp
  def mark_run(%Monitor{} = monitor) do
    Monitor.changeset(monitor, %{last_run_at: Timex.now()})
    |> Repo.update()
    |> notify(:update)
  end

  @spec run_monitor(Monitor.t) :: alert_resp | :ignore
  def run_monitor(%Monitor{} = monitor) do
    monitor = Repo.preload(monitor, [:alert, :workbench, :user, service: :cluster])
    with {:ok, result, results} <- MonitorImpl.query(monitor),
         {:ok, attrs} <- monitor_attrs(monitor, result, results) do
      start_transaction()
      |> add_operation(:update, fn _ -> monitor_alert(monitor, attrs, result) end)
      |> add_operation(:monitor, fn _ ->
        Monitor.changeset(monitor, %{state: result})
        |> Repo.update()
        |> notify(:update)
      end)
      |> execute(extract: :update)
      |> case do
        {:ok, :ignore} -> :ignore
        res -> res
      end
    end
  end

  @doc """
  Live threshold preview for a monitor: runs the configured query and returns
  timeseries points plus the threshold for charting in the UI.
  """
  @spec preview_monitor(Monitor.t) :: {:ok, map} | Console.error
  def preview_monitor(%Monitor{} = monitor) do
    monitor = Repo.preload(monitor, [:workbench, :user, service: :cluster])
    with {:ok, _state, results} <- MonitorImpl.query(monitor) do
      {:ok, %{
        threshold: monitor.threshold && monitor.threshold.value,
        metrics: Enum.flat_map(results, &preview_metric/1)
      }}
    end
  end

  defp preview_metric(%{timestamp: ts, count: count}),
    do: [%{timestamp: preview_unix(ts), value: to_string(count)}]
  defp preview_metric(%{timestamp: ts, value: value}),
    do: [%{timestamp: preview_unix(ts), value: to_string(value)}]
  defp preview_metric(_), do: []

  defp preview_unix(%DateTime{} = dt), do: DateTime.to_unix(dt)
  defp preview_unix(%NaiveDateTime{} = ndt),
    do: DateTime.from_naive!(ndt, "Etc/UTC") |> DateTime.to_unix()
  defp preview_unix(n) when is_number(n), do: n
  defp preview_unix(_), do: 0

  defp monitor_alert(%Monitor{alert: %Alert{} = alert}, attrs, :resolved) do
    Alert.changeset(alert, attrs)
    |> Repo.update()
    |> notify(:create)
  end
  defp monitor_alert(%Monitor{alert: alert}, attrs, :firing) do
    Alert.changeset(alert || %Alert{}, attrs)
    |> Repo.insert_or_update()
    |> notify(:create)
  end
  defp monitor_alert(_, _, _), do: {:ok, :ignore}

  defp monitor_attrs(%Monitor{} = monitor, :firing, results), do: MonitorImpl.alert_attrs(monitor, results)
  defp monitor_attrs(%Monitor{id: id}, :resolved, _), do: {:ok, %{monitor_id: id, state: :resolved, fingerprint: id}}

  @doc """
  Create or update a provider, must inclue name in attrs
  """
  @spec upsert_provider(map, User.t) :: provider_resp
  def upsert_provider(%{name: name} = attrs, %User{} = user) do
    case get_provider_by_name(name) do
      %ObservabilityProvider{} = prov -> prov
      nil -> %ObservabilityProvider{}
    end
    |> ObservabilityProvider.changeset(attrs)
    |> allow(user, :write)
    |> when_ok(&Repo.insert_or_update/1)
  end

  @doc """
  create or update an observability provider webhook, must include name in attrs
  """
  @spec upsert_webhook(map, User.t) :: webhook_resp
  def upsert_webhook(%{name: name} = attrs, %User{} = user) do
    existing = get_webhook_by_name(name) |> Repo.preload([:read_bindings, :write_bindings])
    action = if existing, do: :update, else: :create

    (existing || %ObservabilityWebhook{})
    |> ObservabilityWebhook.changeset(attrs)
    |> allow(user, :write)
    |> when_ok(&Repo.insert_or_update/1)
    |> notify(action)
  end

  @doc """
  Delete a provider by id
  """
  @spec delete_provider(binary, User.t) :: provider_resp
  def delete_provider(id, %User{} = user) do
    get_provider!(id)
    |> allow(user, :write)
    |> when_ok(:delete)
  end

  @doc """
  Delete a webhook by id
  """
  @spec delete_webhook(binary, User.t) :: webhook_resp
  def delete_webhook(id, %User{} = user) do
    get_webhook!(id)
    |> allow(user, :write)
    |> when_ok(:delete)
    |> notify(:delete)
  end

  @doc """
  Fetches an alert by id if the user can read it
  """
  @spec get_alert(binary, User.t) :: alert_resp
  def get_alert(id, %User{} = user) do
    get_alert!(id)
    |> accessible(user, :read)
  end

  @doc """
  Determines if an individual alert is accessible from a user to perform the given action, returning the alert if so.

  Alerts are listed under every parent they're attached to (service, cluster, project, flow, workbench), so reads
  are allowed through any of them.  Other actions are checked against the most specific parent only.
  """
  @spec accessible(Alert.t, User.t, atom) :: alert_resp
  def accessible(%Alert{} = alert, %User{} = user, :read) do
    alert = Repo.preload(alert, alert_parents())

    alert_parents(alert)
    |> Enum.any?(&readable?(&1, user))
    |> case do
      true -> {:ok, alert}
      false -> {:error, :forbidden}
    end
  end

  def accessible(%Alert{} = alert, %User{} = user, action) do
    alert = Repo.preload(alert, alert_parents())
    with [parent | _] <- alert_parents(alert),
         {:ok, _} <- allow(parent, user, action) do
      {:ok, alert}
    else
      [] -> {:error, :forbidden}
      error -> error
    end
  end

  @doc """
  The parents of this alert (`:service`, `:cluster`, `:project`, `:flow`, `:workbench`) the user can read, so
  clients can link to a page the user can actually open.
  """
  @spec readable_parents(Alert.t, User.t) :: [atom]
  def readable_parents(%Alert{} = alert, %User{} = user) do
    alert = Repo.preload(alert, alert_parents())
    Enum.filter(alert_parents(), fn key ->
      case Map.get(alert, key) do
        nil -> false
        parent -> readable?(parent, user)
      end
    end)
  end

  defp readable?(parent, user), do: match?({:ok, _}, allow(parent, user, :read))

  defp alert_parents(), do: [:service, :cluster, :project, :flow, :workbench]

  defp alert_parents(%Alert{} = alert) do
    alert_parents()
    |> Enum.map(&Map.get(alert, &1))
    |> Enum.filter(& &1)
  end

  @doc """
  Persists the resolution associated with this alert, cannot be done if the user doesn't have write access
  """
  @spec set_resolution(map, binary, User.t) :: {:ok, AlertResolution.t} | Console.error
  def set_resolution(attrs, alert_id, %User{} = user) do
    start_transaction()
    |> add_operation(:alert, fn _ ->
      get_alert!(alert_id)
      |> accessible(user, :write)
    end)
    |> add_operation(:upsert, fn _ ->
      case Repo.get_by(AlertResolution, alert_id: alert_id) do
        %AlertResolution{} = res -> res
        nil -> %AlertResolution{alert_id: alert_id}
      end
      |> AlertResolution.changeset(attrs)
      |> Repo.insert_or_update()
    end)
    |> execute(extract: :upsert)
    |> notify(:create)
  end

  @doc """
  Saves a set of parsed alert data straight to the db
  """
  @spec persist_alert([map]) :: {:ok, Alert.t} | error
  def persist_alert(alerts) when is_list(alerts) do
    Enum.with_index(alerts)
    |> Enum.reduce(start_transaction(), fn
      {%{fingerprint: fp} = attrs, ind}, acc when is_binary(fp) ->
        add_operation(acc, {:alert, ind}, fn _ ->
          case Repo.get_by(Alert, fingerprint: fp) do
            %Alert{} = alert -> Repo.preload(alert, [:tags])
            nil -> %Alert{fingerprint: fp}
          end
          |> Alert.changeset(attrs)
          |> Repo.insert_or_update()
        end)
      _, acc -> acc
    end)
    |> execute()
    |> case do
      {:ok, res} ->
        Enum.each(res, fn {_, alert} -> handle_notify(PubSub.AlertCreated, alert) end)
        {:ok, res}
      err -> err
    end
  end

  @doc """
  Gathers a heat map of pod utilization for the given cluster or service
  """
  @spec heat_map(Cluster.t | Service.t, :pod | :namespace | :node) :: {:ok, map} | error
  def heat_map(resource, flavor \\ :pod)
  def heat_map(%Cluster{handle: cluster}, flavor) do
    queries(:heat, flavor)
    |> bulk_query(%{cluster: cluster, filter: "", rate: "2h"})
  end

  def heat_map(%Service{namespace: ns} = service, flavor) when flavor in [:pod, :node] do
    %Service{cluster: %Cluster{handle: cluster}} =
      Repo.preload(service, [:cluster])

    queries(:heat, flavor)
    |> bulk_query(%{cluster: cluster, filter: ",namespace=\"#{ns}\"", rate: "2h"})
  end

  def heat_map(_, flavor), do: {:error, "cannot aggregate utilization by #{flavor} for that resource"}

  @doc """
  Queries memory usage by pod for a given cluster and filters those that don't exceed a significant threshold
  """
  @spec noisy_neighbors(Cluster.t) :: {:ok, map} | error
  def noisy_neighbors(%Cluster{handle: cluster}) do
    queries(:noisy)
    |> bulk_query(%{cluster: cluster, rate: "2h"})
    |> case do
      {:ok, %{cpu: %Prometheus.Data{result: cpu} = cpu_res, memory: %Prometheus.Data{result: memory} = mem_res}} ->
        cpu    = Enum.filter(cpu, & &1.value > @noisy_threshold)
        memory = Enum.filter(memory, & &1.value > @noisy_threshold)
        {:ok, %{cpu: %{cpu_res | result: cpu}, memory: %{mem_res | result: memory}}}
      err -> err
    end
  end

  @doc """
  Queries opinionated metrics for a set of different, relevant scopes.  Each metric is its own
  prometheus range query, so `keys` limits it to the metrics the caller will render.
  """
  @spec query(
    Cluster.t | {Cluster.t, binary} | {:usage, Cluster.t, :cluster | :namespace | :node, [atom]} |
      {:usage, Service.t, :service | :pod, [atom]} | {:node_usage, Cluster.t, binary, :node | :namespace | :pod, [atom]} |
      {:pod, Cluster.t, binary, binary} | Service.t | ServiceComponent.t,
    binary, binary, binary, [atom] | :all
  ) :: {:ok, map} | error
  def query(scope, start, stop, step, keys \\ :all)

  def query(%Cluster{handle: cluster}, start, stop, step, keys) do
    queries(:cluster)
    |> only_keys(keys)
    |> bulk_range_query(%{cluster: cluster, rate: rate_window(step)}, start, stop, step)
  end

  def query({:usage, %Cluster{handle: cluster}, grouping, keys}, start, stop, step, _) do
    queries(:cluster_usage, grouping)
    |> Keyword.take(keys)
    |> bulk_range_query(%{cluster: cluster, rate: rate_window(step)}, start, stop, step)
  end

  def query({:usage, %Service{namespace: ns} = service, grouping, keys}, start, stop, step, _) do
    %{cluster: %Cluster{handle: cluster}} = Repo.preload(service, [:cluster])

    queries(:service_usage, grouping)
    |> Keyword.take(keys)
    |> bulk_range_query(%{cluster: cluster, namespace: ns, rate: rate_window(step)}, start, stop, step)
  end

  def query({:node_usage, %Cluster{handle: cluster}, node, grouping, keys}, start, stop, step, _) do
    queries(:node_usage, grouping)
    |> Keyword.take(keys)
    |> bulk_range_query(%{cluster: cluster, node: node, rate: rate_window(step)}, start, stop, step)
  end

  def query({%Cluster{handle: cluster}, node}, start, stop, step, keys) do
    queries(:node)
    |> only_keys(keys)
    |> bulk_range_query(%{cluster: cluster, instance: node, rate: rate_window(step)}, start, stop, step)
  end

  def query(%Service{namespace: ns} = service, start, stop, step, keys) do
    service = Repo.preload(service, [:cluster])
    bulk_range_query(
      only_keys(queries(:service), keys),
      [cluster: service.cluster.handle, namespace: ns, rate: rate_window(step)],
      start,
      stop,
      step
    )
  end

  def query({:pod, %Cluster{handle: cluster}, namespace, name}, start, stop, step, keys) do
    queries(:pod)
    |> only_keys(keys)
    |> bulk_range_query(
      [cluster: cluster, namespace: namespace, name: name, rate: rate_window(step)],
      start,
      stop,
      step
    )
  end

  def query(%ServiceComponent{} = component, start, stop, step, keys) do
    component = Repo.preload(component, [service: :cluster])
    with {:ok, args} <- component_args(component) do
      queries(:component)
      |> only_keys(keys)
      |> bulk_range_query(Keyword.put(args, :rate, rate_window(step)), start, stop, step)
    end
  end

  defp only_keys(queries, :all), do: queries
  defp only_keys(queries, keys) when is_list(keys), do: Keyword.take(queries, keys)

  defp component_args(%ServiceComponent{group: "apps", version: "v1", kind: kind, name: name, namespace: ns} = comp)
    when kind in ~w(DaemonSet daemonsets),
      do: {:ok, [namespace: ns, name: name, cluster: comp.service.cluster.handle, regex: "-[a-z0-9]+"]}
  defp component_args(%ServiceComponent{group: "apps", version: "v1", kind: kind, name: name, namespace: ns} = comp)
    when kind in ~w(Deployment deployments),
      do: {:ok, [namespace: ns, name: name, cluster: comp.service.cluster.handle, regex: "-[a-z0-9]+-?[a-z0-9]+"]}
  defp component_args(%ServiceComponent{group: "apps", version: "v1", kind: kind, name: name, namespace: ns} = comp)
    when kind in ~w(StatefulSet statefulsets),
      do: {:ok, [namespace: ns, name: name, cluster: comp.service.cluster.handle, regex: "-[0-9]+"]}
  defp component_args(%ServiceComponent{group: g, kind: k}), do: {:error, "unsupported component kind #{g}/#{k}"}

  # Keep CPU rates stable even when range-query resolution is shortened for a
  # higher-density chart.  A rate window below five minutes is unreliable for
  # the common 30-60 second Prometheus scrape intervals.
  defp rate_window(step) do
    with {:ok, duration} <- Console.convert_duration(step) do
      duration
      |> Timex.Duration.to_seconds()
      |> max(@minimum_rate_window_seconds)
      |> Console.format_duration()
    else
      _ -> "5m"
    end
  end

  defp bulk_query(queries, ctx) do
    with {:ok, client} <- get_connection(:prometheus) do
      Task.async_stream(queries, fn {name, query} ->
        case PrometheusClient.query(client, query, ctx) do
          {:ok, %{data: %{result: results}}} -> {name, results}
          err ->
            Logger.error "prometheus query #{query} failed: #{inspect(err)}"
            {name, []}
        end
      end, max_concurrency: 5, timeout: task_timeout(PrometheusClient.query_timeout()), on_timeout: :kill_task)
      |> Enum.filter(fn
        {:ok, _} -> true
        _ -> false
      end)
      |> Map.new(fn {:ok, v} -> v end)
      |> ok()
    end
  end

  defp bulk_range_query(queries, ctx, start, stop, step) do
    with {:ok, client} <- get_connection(:prometheus) do
      Task.async_stream(queries, fn {name, query} ->
        case PrometheusClient.query(client, query, start, stop, step, ctx) do
          {:ok, %{data: %{result: results}}} -> {name, results}
          err ->
            Logger.error "prometheus query #{query} failed: #{inspect(err)}"
            {name, []}
        end
      end, max_concurrency: 5, timeout: task_timeout(PrometheusClient.range_query_timeout()), on_timeout: :kill_task)
      |> Enum.filter(fn
        {:ok, _} -> true
        _ -> false
      end)
      |> Map.new(fn {:ok, v} -> v end)
      |> ok()
    end
  end

  # leaves room for the client's 30s connect timeout on top of the receive timeout, so the
  # http request normally fails first; a killed task drops just that metric rather than
  # crashing the whole resolver
  defp task_timeout(request_timeout), do: request_timeout + :timer.seconds(45)

  defp get_connection(scope) do
    with %DeploymentSettings{} = settings <- Settings.fetch(),
         %DeploymentSettings.Connection{} = conn <- find(settings, scope) do
      {:ok, conn}
    else
      _ -> {:error, "#{scope} client not configured"}
    end
  end

  defp find(%DeploymentSettings{loki_connection: loki}, :loki), do: loki
  defp find(%DeploymentSettings{prometheus_connection: prometheus}, :prometheus), do: prometheus
  defp find(_, _), do: nil

  defp notify({:ok, %Alert{} = alert}, :create),
    do: handle_notify(PubSub.AlertCreated, alert)
  defp notify({:ok, %ObservabilityWebhook{} = webhook}, :create),
    do: handle_notify(PubSub.ObservabilityWebhookCreated, webhook)
  defp notify({:ok, %ObservabilityWebhook{} = webhook}, :update),
    do: handle_notify(PubSub.ObservabilityWebhookUpdated, webhook)
  defp notify({:ok, %ObservabilityWebhook{} = webhook}, :delete),
    do: handle_notify(PubSub.ObservabilityWebhookDeleted, webhook)
  defp notify({:ok, %AlertResolution{} = res}, :create),
    do: handle_notify(PubSub.AlertResolutionCreated, res)
  defp notify({:ok, %Dashboard{} = dashboard}, :create),
    do: handle_notify(PubSub.DashboardCreated, dashboard)
  defp notify({:ok, %Dashboard{} = dashboard}, :update),
    do: handle_notify(PubSub.DashboardUpdated, dashboard)
  defp notify({:ok, %Dashboard{} = dashboard}, :delete),
    do: handle_notify(PubSub.DashboardDeleted, dashboard)
  defp notify({:ok, %Monitor{} = monitor}, :create),
    do: handle_notify(PubSub.MonitorCreated, monitor)
  defp notify({:ok, %Monitor{} = monitor}, :update),
    do: handle_notify(PubSub.MonitorUpdated, monitor)
  defp notify({:ok, %Monitor{} = monitor}, :delete),
    do: handle_notify(PubSub.MonitorDeleted, monitor)
  defp notify(pass, _), do: pass
end
