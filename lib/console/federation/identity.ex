defmodule Console.Federation.Identity do
  @moduledoc """
  The expected Kubernetes identity of each kind of workload the deployment operator runs.

  For every kind the console can say, from its own records, which cluster the workload runs on, which service account
  and pod it must present, and what it may do, so a workload exchanging its projected service account token
  (`Console.Federation.exchange_workload/3`) is checked against what the console expects rather than anything the workload
  claims.

  The operator registers the identity it gave each workload, namespace, service account and pod name, as it creates it
  (`Console.Federation.Registry`), and that is exactly what the workload's token is held to.  The console and the operator
  share that API rather than naming conventions.

  A workload which was never registered, because its operator predates registration, falls back to what the console can
  work out: pod names derived from run ids, the namespace and service account a stack or sentinel job spec or an agent
  runtime chose, and the defaults the operator reported on its exchange (`Console.Federation.Workloads`), then the
  built in ones below.  That fallback exists for mixed versions, and goes away once every operator registers.

  | kind             | service account                     | namespace                         | pod                            |
  |------------------|-------------------------------------|-----------------------------------|--------------------------------|
  | `stack-run`      | the job spec's, else the default    | the job spec's, else the default  | `stack-<run id>-*`             |
  | `sentinel-run`   | the job spec's, else the default    | the job spec's, else the default  | `sentinel-<job id>-*`          |
  | `agent-run`      | the runtime's, else the default     | the runtime's                     | exactly the run id             |
  | `devbox-gateway` | the default                         | the default                       | the reported prefix            |

  The table is the fallback.  A default namespace is the operator's own unless the operator reported another.
  """
  require Console.Schema.Stack
  require Console.Schema.SentinelRunJob
  require Console.Schema.AgentRun
  alias Console.Repo
  alias Console.Schema.{StackRun, Stack, SentinelRunJob, AgentRun, PodIdentity}

  @kinds ~w(stack-run sentinel-run agent-run devbox-gateway)

  # until an operator reports its own, see `Console.Federation.Workloads`
  @default_service_accounts %{
    "stack-run" => "plrl-stack-run",
    "sentinel-run" => "plrl-sentinel-run",
    "agent-run" => "plrl-agent-run",
    "devbox-gateway" => "devbox-gateway"
  }
  @default_gateway_prefix "devbox-gateway-"
  @cache Console.conf(:local_cache)
  @live_ttl :timer.seconds(30)

  defstruct [:kind, :id, :cluster_id, :namespace, :service_account, :pod, :scopes, :ids, :record]

  # nil namespace, service account or gateway prefix: the kind's default, as the operator reported it
  @type pod_match :: {:prefix, binary} | {:exact, binary} | :gateway
  @type t :: %__MODULE__{
    kind: binary,
    id: binary,
    cluster_id: binary,
    namespace: binary | nil,
    service_account: binary | nil,
    pod: pod_match,
    scopes: [binary],
    ids: [binary],
    # the run the identity belongs to, nil for the gateway, which belongs to the cluster
    record: struct | nil
  }

  def kinds(), do: @kinds

  @doc "The audience a workload of this kind mints its service account token for"
  @spec audience(binary) :: binary
  def audience(kind), do: "plural-#{kind}"

  @doc """
  What the console expects of the workload `id` of `kind`, if it is live.  `id` is the run's id (the cluster's for the
  gateway).
  """
  @spec resolve(binary, binary) :: {:ok, t} | {:error, binary}
  def resolve(kind, id) do
    with {:ok, exp} <- base(kind, id), do: registered(exp)
  end

  @doc """
  The records the console holds about a workload, without what the operator registered for it.  Errors unless the
  workload is live.
  """
  @spec base(binary, binary) :: {:ok, t} | {:error, binary}
  def base("stack-run", id) do
    with {:ok, id} <- uuid(id),
         %StackRun{status: status} = run when not Stack.is_terminal(status) <- Repo.get(StackRun, id) || :missing do
      {:ok, %__MODULE__{
        kind: "stack-run",
        id: id,
        cluster_id: run.cluster_id,
        namespace: job_namespace(run.job_spec),
        service_account: job_service_account(run.job_spec),
        pod: {:prefix, "stack-#{id}-"},
        scopes: ["stack_run.write", "stack_run.state"],
        ids: [id, run.stack_id],
        record: run
      }}
    else
      err -> not_live(err, "stack run")
    end
  end

  def base("sentinel-run", id) do
    with {:ok, id} <- uuid(id),
         %SentinelRunJob{status: status} = job when not SentinelRunJob.is_terminal(status) <- Repo.get(SentinelRunJob, id) || :missing do
      {:ok, %__MODULE__{
        kind: "sentinel-run",
        id: id,
        cluster_id: job.cluster_id,
        namespace: job_namespace(job.job),
        service_account: job_service_account(job.job),
        pod: {:prefix, "sentinel-#{id}-"},
        scopes: ["sentinel_run_job.write"],
        ids: [id],
        record: job
      }}
    else
      err -> not_live(err, "sentinel run")
    end
  end

  def base("agent-run", id) do
    with {:ok, id} <- uuid(id),
         %AgentRun{status: status, runtime: runtime} = run when not AgentRun.is_terminal(status) <-
           (Repo.get(AgentRun, id) |> preload_runtime()) || :missing do
      {:ok, %__MODULE__{
        kind: "agent-run",
        id: id,
        cluster_id: runtime.cluster_id,
        namespace: runtime_namespace(runtime),
        service_account: runtime_service_account(runtime),
        pod: {:exact, id},
        scopes: ["agent_run.write", "agent_run.ai_proxy", "agent_run.workbench"],
        ids: [id],
        record: run
      }}
    else
      err -> not_live(err, "agent run")
    end
  end

  def base("devbox-gateway", id) do
    with {:ok, id} <- uuid(id),
         true <- Console.Federation.federated?(id) || {:error, "cluster is not federated"} do
      {:ok, %__MODULE__{
        kind: "devbox-gateway",
        id: id,
        cluster_id: id,
        pod: :gateway,
        scopes: ["cluster.self"],
        ids: []
      }}
    end
  end

  def base(kind, _), do: {:error, "unknown workload kind #{kind}"}

  # the operator registers the identity it gave a run's pods as it creates them (`Console.Federation.Registry`), which is
  # what the run is held to.  A run created by an operator which doesn't register falls back to the job spec, runtime
  # and reported defaults, until that operator is upgraded.  The gateway's is the cluster's, which it reports as one of
  # its `workloads`.
  defp registered(%__MODULE__{record: %{pod_identity: %PodIdentity{} = pi}} = exp) do
    {:ok, %{exp | namespace: pi.namespace, service_account: pi.service_account, pod: registered_pod(pi)}}
  end
  defp registered(%__MODULE__{kind: "agent-run", namespace: nil}),
    do: {:error, "the agent runtime hasn't reported its namespace yet"}
  defp registered(exp), do: {:ok, exp}

  defp registered_pod(%PodIdentity{pod_name: name}) when is_binary(name), do: {:exact, name}
  defp registered_pod(%PodIdentity{pod_prefix: prefix}), do: {:prefix, prefix}

  # runs which let users shape their job (see `Console.Schema.Gates.JobSpec`) may pick the namespace and service account
  # their pod runs as, which is the identity its token has
  # the operator takes a raw job spec's namespace from its pod template, ignoring the namespace field, as it does here
  defp job_namespace(%{raw: raw}) when is_binary(raw) and raw != "" and raw != "null" do
    case Console.Utils.Yaml.decode(raw) do
      {:ok, %{"template" => %{"metadata" => %{"namespace" => ns}}}} when is_binary(ns) and ns != "" -> ns
      _ -> nil
    end
  end
  defp job_namespace(%{namespace: ns}) when is_binary(ns) and ns != "", do: ns
  defp job_namespace(_), do: nil

  # a raw job spec is used as is, so the service account it names is the one the pod runs as
  defp job_service_account(%{raw: raw}) when is_binary(raw) and raw != "" and raw != "null" do
    case Console.Utils.Yaml.decode(raw) do
      {:ok, %{"template" => %{"spec" => %{"serviceAccountName" => sa}}}} when is_binary(sa) and sa != "" -> sa
      _ -> nil
    end
  end
  defp job_service_account(%{service_account: sa}) when is_binary(sa) and sa != "", do: sa
  defp job_service_account(_), do: nil

  defp preload_runtime(nil), do: nil
  defp preload_runtime(run), do: Repo.preload(run, [:runtime])

  defp runtime_service_account(%{target_service_account: sa}) when is_binary(sa) and sa != "", do: sa
  defp runtime_service_account(_), do: nil

  defp runtime_namespace(%{target_namespace: ns}) when is_binary(ns) and ns != "", do: ns
  defp runtime_namespace(_), do: nil

  defp not_live({:error, _} = err, _), do: err
  defp not_live(_, what), do: {:error, "#{what} not found or no longer running"}

  defp uuid(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, "invalid id"}
    end
  end
  defp uuid(_), do: {:error, "invalid id"}

  @doc """
  Whether a presented, verified service account identity is the one expected.  `fed` supplies what the operator reported
  for anything the expectation leaves to the kind's defaults.
  """
  @spec matches?(t, Console.Schema.ClusterFederation.t, %{namespace: binary, service_account: binary, pod: binary}) :: boolean
  def matches?(%__MODULE__{kind: kind} = exp, fed, %{namespace: ns, service_account: sa, pod: pod}) do
    reported = reported(fed, kind)

    ns == (exp.namespace || reported["namespace"] || fed.operator_namespace) and
      sa == (exp.service_account || reported["service_account"] || Map.fetch!(@default_service_accounts, kind)) and
      pod_matches?(pod_rule(exp.pod, reported), pod)
  end

  defp reported(%{workloads: %{} = workloads}, kind), do: Map.get(workloads, kind) || %{}
  defp reported(_, _), do: %{}

  defp pod_rule(:gateway, reported), do: {:prefix, reported["pod_prefix"] || @default_gateway_prefix}
  defp pod_rule(rule, _), do: rule

  defp pod_matches?({:exact, name}, pod), do: Plug.Crypto.secure_compare(name, pod)
  # the prefix includes the trailing dash so one run's name can't match another run's pods
  defp pod_matches?({:prefix, prefix}, pod), do: String.starts_with?(pod, prefix) and byte_size(pod) > byte_size(prefix)

  @doc """
  Whether a workload is still live, cached briefly as it's checked on every request made with its token.  The operator
  is handled by `Console.Federation.Workload`.
  """
  @spec live?(binary, binary) :: boolean
  def live?(kind, id) when kind in @kinds do
    !!Console.Cache.fetch_or_store(@cache, {:workload_live, kind, id}, fn ->
      case resolve(kind, id) do
        {:ok, _} -> true
        _ -> nil
      end
    end, ttl: @live_ttl, negative_ttl: :timer.seconds(5))
  end
  def live?(_, _), do: false
end
