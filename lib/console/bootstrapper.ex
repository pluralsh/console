defmodule Console.Bootstrapper do
  use GenServer
  require Logger
  alias Console.Schema.GitRepository
  alias Console.Deployments.Git.Discovery

  defmodule State, do: defstruct [:output, :cloned]

  def start_link(opts \\ :ok) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def init(_) do
    Process.flag(:trap_exit, true)
    if Console.conf(:initialize) do
      :timer.send_interval(:timer.minutes(30), :migrate)
      send self(), :migrate
      send self(), :kick
      send self(), :force_flip
    end

    write_token_file!()
    send self(), :seed_federation
    if Application.get_env(:console, :warm_jwt_keys, false), do: send(self(), :jwt_keys)
    {:ok, %State{}}
  end

  def kick(), do: GenServer.cast(__MODULE__, :start)

  def git_enabled?(), do: !Console.conf(:initialize)

  def status(), do: %{cloned: false, output: ""}

  def handle_info(:migrate, state) do
    with {:error, err} <- Console.Deployments.Settings.migrate_agents(),
      do: Logger.info("didn't migrate agents due to: #{inspect(err)}")
    {:noreply, state}
  end

  def handle_info(:kick, state) do
    Console.Repo.all(GitRepository)
    |> Enum.each(&Discovery.start/1)
    {:noreply, state}
  end

  def handle_info(:force_flip, state) do
    case Console.Deployments.Init.force_flip() do
      {:ok, %{}} -> {:noreply, state}
      _ -> {:noreply, state}
    end
  end

  # the first key is made here rather than by whoever is first to sign in, so it's there, and published, before anything is
  def handle_info(:jwt_keys, state) do
    case Console.JWT.Keys.signing_jwk() do
      {:ok, _} -> :ok
      err -> Logger.error("could not load the jwt signing keys: #{inspect(err)}")
    end
    {:noreply, state}
  rescue
    e -> Logger.error("could not load the jwt signing keys: #{Exception.message(e)}"); {:noreply, state}
  end

  def handle_info(:seed_federation, state) do
    case Console.Federation.Mgmt.seed() do
      {:ok, _} -> :ok
      err -> Logger.info("didn't seed the management cluster credential: #{inspect(err)}")
    end
    {:noreply, state}
  end

  def handle_info(_, state), do: {:noreply, state}

  defp write_token_file!() do
    Path.join(Console.conf(:sidecar_token_path), "token")
    |> File.write!(Console.conf(:sidecar_token))
  end
end
