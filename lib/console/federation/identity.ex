defmodule Console.Federation.Identity do
  @moduledoc """
  The expected Kubernetes identity of each kind of workload the deployment operator runs.

  For every kind the console can say, from its own records, which cluster the workload runs on, which service account
  and pod it must present, and what it may do, so a workload exchanging its projected service account token
  (`Console.Federation.exchange_workload/3`) is checked against what the console expects rather than anything the workload
  claims.  Names the console derives itself (stack and sentinel runs, the gateway) are inferred, while the one thing only
  the operator knows, the namespace its agent run pods go in, is reported by the operator on the runtime.

  | kind             | service account                          | pod                               | bound to                     |
  |------------------|------------------------------------------|-----------------------------------|------------------------------|
  | `stack-run`      | the job spec's, else `plrl-stack-run`    | `stack-<run id>-*` (the job's)    | the run and its stack        |
  | `sentinel-run`   | the job spec's, else `plrl-sentinel-run` | `sentinel-<job id>-*`             | the sentinel run job         |
  | `agent-run`      | the runtime's, else `plrl-agent-run`     | exactly the run id                | the run                      |
  | `devbox-gateway` | `devbox-gateway`                         | `devbox-gateway-*`                | the cluster                  |

  A stack or sentinel job spec can name a namespace and service account (for cloud workload identity, say), and the
  operator's namespace and its default service account are used otherwise.
  """
  require Console.Schema.Stack
  require Console.Schema.SentinelRunJob
  require Console.Schema.AgentRun
  alias Console.Repo
  alias Console.Schema.{StackRun, Stack, SentinelRunJob, AgentRun}

  @kinds ~w(stack-run sentinel-run agent-run devbox-gateway)
  @cache Console.conf(:local_cache)
  @live_ttl :timer.seconds(30)

  defstruct [:kind, :id, :cluster_id, :namespace, :service_account, :pod, :scopes, :ids]

  @type pod_match :: {:prefix, binary} | {:exact, binary}
  @type t :: %__MODULE__{
    kind: binary,
    id: binary,
    cluster_id: binary,
    namespace: binary | nil,
    service_account: binary,
    pod: pod_match,
    scopes: [binary],
    ids: [binary]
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
  def resolve("stack-run", id) do
    with {:ok, id} <- uuid(id),
         %StackRun{status: status} = run when not Stack.is_terminal(status) <- Repo.get(StackRun, id) || :missing do
      {:ok, %__MODULE__{
        kind: "stack-run",
        id: id,
        cluster_id: run.cluster_id,
        namespace: job_namespace(run.job_spec),
        service_account: job_service_account(run.job_spec, "plrl-stack-run"),
        pod: {:prefix, "stack-#{id}-"},
        scopes: ["stack_run.write", "stack_run.state"],
        ids: [id, run.stack_id]
      }}
    else
      err -> not_live(err, "stack run")
    end
  end

  def resolve("sentinel-run", id) do
    with {:ok, id} <- uuid(id),
         %SentinelRunJob{status: status} = job when not SentinelRunJob.is_terminal(status) <- Repo.get(SentinelRunJob, id) || :missing do
      {:ok, %__MODULE__{
        kind: "sentinel-run",
        id: id,
        cluster_id: job.cluster_id,
        namespace: job_namespace(job.job),
        service_account: job_service_account(job.job, "plrl-sentinel-run"),
        pod: {:prefix, "sentinel-#{id}-"},
        scopes: ["sentinel_run_job.write"],
        ids: [id]
      }}
    else
      err -> not_live(err, "sentinel run")
    end
  end

  def resolve("agent-run", id) do
    with {:ok, id} <- uuid(id),
         %AgentRun{status: status, runtime: runtime} = _run when not AgentRun.is_terminal(status) <-
           (Repo.get(AgentRun, id) |> preload_runtime()) || :missing,
         {:ok, ns} <- runtime_namespace(runtime) do
      {:ok, %__MODULE__{
        kind: "agent-run",
        id: id,
        cluster_id: runtime.cluster_id,
        namespace: ns,
        service_account: runtime_service_account(runtime),
        pod: {:exact, id},
        scopes: ["agent_run.write", "agent_run.ai_proxy", "agent_run.workbench"],
        ids: [id]
      }}
    else
      {:error, _} = err -> err
      err -> not_live(err, "agent run")
    end
  end

  def resolve("devbox-gateway", id) do
    with {:ok, id} <- uuid(id),
         true <- Console.Federation.federated?(id) || {:error, "cluster is not federated"} do
      {:ok, %__MODULE__{
        kind: "devbox-gateway",
        id: id,
        cluster_id: id,
        service_account: "devbox-gateway",
        pod: {:prefix, "devbox-gateway-"},
        scopes: ["cluster.self"],
        ids: []
      }}
    end
  end

  def resolve(kind, _), do: {:error, "unknown workload kind #{kind}"}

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
  defp job_service_account(%{raw: raw}, default) when is_binary(raw) and raw != "" and raw != "null" do
    case Console.Utils.Yaml.decode(raw) do
      {:ok, %{"template" => %{"spec" => %{"serviceAccountName" => sa}}}} when is_binary(sa) and sa != "" -> sa
      _ -> default
    end
  end
  defp job_service_account(%{service_account: sa}, _) when is_binary(sa) and sa != "", do: sa
  defp job_service_account(_, default), do: default

  defp preload_runtime(nil), do: nil
  defp preload_runtime(run), do: Repo.preload(run, [:runtime])

  defp runtime_service_account(%{target_service_account: sa}) when is_binary(sa) and sa != "", do: sa
  defp runtime_service_account(_), do: "plrl-agent-run"

  defp runtime_namespace(%{target_namespace: ns}) when is_binary(ns) and ns != "", do: {:ok, ns}
  defp runtime_namespace(_), do: {:error, "the agent runtime hasn't reported its namespace yet"}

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
  Whether a presented, verified service account identity is the one expected, `namespace` being the operator's
  namespace unless the expectation names its own.
  """
  @spec matches?(t, binary, %{namespace: binary, service_account: binary, pod: binary}) :: boolean
  def matches?(%__MODULE__{} = exp, operator_namespace, %{namespace: ns, service_account: sa, pod: pod}) do
    ns == (exp.namespace || operator_namespace) and sa == exp.service_account and pod_matches?(exp.pod, pod)
  end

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
