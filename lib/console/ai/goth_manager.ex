defmodule Console.AI.GothManager do
  use GenServer

  defmodule State, do: defstruct [:fingerprint, :process, :name]

  @error {:error, "could not fetch Google access token"}

  def start_link(_ \\ :ok) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def init(_config) do
    Process.flag(:trap_exit, true)
    {:ok, %State{}}
  end

  def fetch(creds) do
    Console.Retrier.retry(fn -> request(creds) end, pause: 50, max: 2)
  end

  # A GenServer.call exit contains the original credentials. Keep it out of Retrier's logs.
  defp request(creds) do
    GenServer.call(__MODULE__, {:fetch, creds}, 6_000)
  catch
    :exit, _ -> @error
  end

  def handle_call({:fetch, creds}, _, state) do
    fingerprint = :crypto.hash(:sha256, :erlang.term_to_binary(creds, [:deterministic]))
    with {:ok, worker} <- worker(state, fingerprint, creds) do
      fetch_token(worker)
    else
      _ -> {:reply, @error, %State{}}
    end
  end

  def handle_info({:EXIT, pid, _}, %State{process: pid}), do: {:noreply, %State{}}
  def handle_info(_, state), do: {:noreply, state}

  defp worker(%State{fingerprint: fingerprint} = state, fingerprint, _), do: {:ok, state}
  defp worker(%State{process: pid}, fingerprint, creds) do
    maybe_stop(pid)
    # A fresh registry name prevents a pending exit from exposing the previous token.
    name = make_ref()
    with :ok <- validate_key(creds[:source]),
         {:ok, pid} <- Goth.start_link(Keyword.put(creds, :name, name)),
      do: {:ok, %State{process: pid, name: name, fingerprint: fingerprint}}
  rescue
    _ -> @error
  catch
    :exit, _ -> @error
  end

  # A malformed key can crash Goth during prefetch and include the key in its crash report.
  defp validate_key({:service_account, %{"private_key" => pem}}) do
    with [entry] <- :public_key.pem_decode(pem),
         :RSAPrivateKey <- elem(:public_key.pem_entry_decode(entry), 0),
      do: :ok
  end
  defp validate_key(_), do: :ok

  defp fetch_token(%State{name: name} = state) do
    case Goth.fetch(name) do
      {:ok, _} = result -> {:reply, result, state}
      _ -> reset(state)
    end
  rescue
    _ -> reset(state)
  catch
    :exit, _ -> reset(state)
  end

  defp reset(%State{process: pid}) do
    maybe_stop(pid)
    {:reply, @error, %State{}}
  end

  defp maybe_stop(pid) when is_pid(pid), do: Process.exit(pid, :kill)
  defp maybe_stop(_), do: :ok
end
