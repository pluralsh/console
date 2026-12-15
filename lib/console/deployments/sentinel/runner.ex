defmodule Console.Deployments.Sentinel.Runner do
  @moduledoc """
  This is a top-level coordinator genserver for individual checks within a sentinel.  The basic flow is:

  * spawn each check as a separate linked genserver process.
  * genservers report back to this process via {:update, _, _} or {:status, _, _} messages.
  * persist results of those messages accordingly
  * if a status reports a check as failed, remove it from the tracked checks
  * once all checks are done, finalize the state of the sentinel run

  Also need to handle down events from children appropriately (hence the linking).

  This is modeled via genservers because it is simply the easiest way to organize them as independent concurrent
  processes.
  """
  use GenServer
  use Console.Services.Base
  alias Console.Repo
  alias Console.Schema.{Sentinel, SentinelRun, GitRepository}
  alias Console.Deployments.{Git.Discovery, Tar, Sentinels}
  alias Console.Deployments.Sentinel.Impl
  require Logger

  defmodule State, do: defstruct [:source_pid, :run, checks: %{}, results: %{}]

  def start(%SentinelRun{} = run, source_pid \\ nil) do
    GenServer.start(__MODULE__, {run, source_pid})
  end

  def init({%SentinelRun{} = run, source_pid}) do
    Process.flag(:trap_exit, true)
    Process.send_after(self(), :timeout, :timer.minutes(30))
    {:ok, %State{run: run, source_pid: source_pid}, {:continue, :boot}}
  end

  def handle_continue(:boot, %State{run: run, source_pid: source_pid} = state) do
    run = Repo.preload(run, [:errors, sentinel: :repository])
    Logger.info "booting sentinel run #{run.id}"
    with %SentinelRun{checks: [_ | _] = checks} <- run,
         {:ok, rules} <- rule_files(run) do
      # checks that read from a cluster the sentinel isn't allowed to reach never start, they just fail
      {allowed, denied} = Enum.split_with(checks, &(Sentinels.check_scope(&1, run.sentinel) == :ok))
      results = Map.new(denied, fn %Sentinel.SentinelCheck{name: name} = check ->
        {:error, reason} = Sentinels.check_scope(check, run.sentinel)
        Logger.warning "sentinel run #{run.id} check #{name} refused: #{reason}"
        {name, %{status: :failed, reason: reason}}
      end)

      check_runners = Enum.reduce(allowed, %{}, fn check, acc ->
        {:ok, pid} = start_check(check, run, rules)
        Logger.info "started check #{check.name}"
        Process.monitor(pid)
        Map.put(acc, pid, check)
      end)

      case map_size(check_runners) do
        0 -> save_results(%{state | run: run, checks: %{}, results: results})
        _ -> {:noreply, %{state | run: run, checks: check_runners, results: results}}
      end
    else
      {:error, err} ->
        do_update(%{status: :failed, errors: svc_errors(err)}, run, source_pid)
        {:stop, :normal, state}
      _ ->
        do_update(%{status: :success}, run, source_pid)
        {:stop, :normal, state}
    end
  end

  defp svc_errors(err) when is_binary(err), do: [%{source: "rules", message: err}]
  defp svc_errors(err), do: [%{source: "rules", message: inspect(err)}]

  def handle_info({:DOWN, _, :process, pid, _}, %State{checks: checks, results: results} = state) do
    case Map.pop(checks, pid) do
      {%Sentinel.SentinelCheck{name: name}, checks} ->
        results = Map.put(results, name, %{status: :failed, reason: "Check process ended prematurely"})
        save_results(%{state | checks: checks, results: results})
      _ -> {:noreply, state}
    end
  end

  def handle_info({:update, pid, status}, %State{checks: checks, results: results} = state) do
    case checks do
      %{^pid => %Sentinel.SentinelCheck{name: name}} ->
        results = Map.put(results, name, status)
        save_results(%{state | results: results, checks: checks})
      _ -> {:noreply, state}
    end
  end

  def handle_info({:status, pid, status}, %State{checks: checks, results: results} = state) do
    case Map.pop(checks, pid) do
      {%Sentinel.SentinelCheck{name: name}, checks} ->
        Logger.info "check #{name} status: #{inspect(status)}"
        results = Map.put(results, name, status)
        save_results(%{state | results: results, checks: checks})
      _ -> {:noreply, state}
    end
  end

  def handle_info(:timeout, %State{checks: checks} = state) do
    Enum.each(checks, fn {pid, _} -> GenServer.stop(pid) end)
    {:stop, :normal, state}
  end
  def handle_info(_, state), do: {:noreply, state}

  def terminate(_, %State{run: run, checks: checks, source_pid: source_pid}) when map_size(checks) > 0,
    do: do_update(%{status: :failed}, run, source_pid)
  def terminate(_, _), do: :ok

  defp save_results(%State{run: run, results: results, checks: checks, source_pid: source_pid} = state) do
    do_update(%{
      status: status(checks, results),
      results: Enum.map(results, fn {name, result} -> to_status(name, result) end)
    }, run, source_pid)
    |> case do
      {:ok, %SentinelRun{status: s} = run} when s in ~w(success failed)a ->
        {:stop, :normal, %{state | run: run}}
      {:ok, %SentinelRun{status: :pending} = run} ->
        {:noreply, %{state | run: run}}
      {:error, _} -> {:noreply, state}
    end
  end

  defp do_update(attrs, %SentinelRun{} = run, source_pid) do
    start_transaction()
    |> add_operation(:sentinel, fn _ ->
      Sentinel.changeset(run.sentinel, Map.take(attrs, [:status]))
      |> Repo.update()
    end)
    |> add_operation(:run, fn _ ->
      SentinelRun.changeset(run, Map.put(attrs, :errors, []))
      |> Repo.update()
    end)
    |> execute(extract: :run)
    |> Sentinels.record_status(run)
    |> notify(:update, source_pid)
  end

  defp rule_files(%SentinelRun{sentinel: %Sentinel{repository: %GitRepository{} = repo, git: git}}) do
    with {:ok, f} <- Discovery.fetch(repo, git),
         {:ok, contents} <- Tar.tar_stream(f),
      do: {:ok, Map.new(contents)}
  end
  defp rule_files(_), do: {:ok, %{}}

  defp status(checks, _) when map_size(checks) > 0, do: :pending
  defp status(_, results) do
    case Enum.all?(results, fn {_, %{status: status}} -> status == :success end) do
      true -> :success
      false -> :failed
    end
  end

  defp to_status(name, result) do
    Map.take(result, ~w(status reason job_count successful_count failed_count)a)
    |> Map.put(:name, name)
  end

  defp start_check(%Sentinel.SentinelCheck{type: :integration_test} = check, run, _),
    do: Impl.Job.start(run, check, self())
  defp start_check(%Sentinel.SentinelCheck{type: :log} = check, _, rules),
    do: Impl.Log.start(check, self(), rules)
  defp start_check(%Sentinel.SentinelCheck{type: :kubernetes} = check, _, rules),
    do: Impl.Kubernetes.start(check, self(), rules)

  defp notify({:ok, %SentinelRun{} = run}, :update, source_pid),
    do: handle_notify(Console.PubSub.SentinelRunUpdated, run, source_pid: source_pid || self())
  defp notify(pass, _, _), do: pass
end
