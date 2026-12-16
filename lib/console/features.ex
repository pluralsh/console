defmodule Console.Features do
  use GenServer
  require Logger
  alias Console.Plural.{Accounts, Account, Features, Subscription, Plan}

  def start_link(_opts \\ :ok) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def start() do
    GenServer.start_link(__MODULE__, :ok)
  end

  # fetched from the plural api only where it's polled: elsewhere (tests) a call at boot can only fail, and logs that
  # it did, before a single test runs
  def init(_) do
    state = {%Features{}, nil}
    case Console.conf(:initialize) do
      true ->
        :timer.send_interval(:timer.seconds(60), :poll)
        send self(), :poll
        {:ok, fetch_state(state)}
      _ -> {:ok, state}
    end
  end

  def available?(feature) do
    case fetch() do
      %{^feature => true} -> true
      _ -> false
    end
  end

  def expiry() do
    with key when is_binary(key) <- Console.conf(:license_key),
         {:ok, %{"exp" => exp}} when is_integer(exp) and exp > 0 <- Joken.peek_header(key) do
      DateTime.from_unix(exp)
    else
      _ -> nil
    end
  end

  def cluster_max() do
    case account() do
      %Account{subscription: %Subscription{plan: %Plan{maximumClusters: max}}} when is_integer(max) -> max
      _ -> :infinity
    end
  end

  def fetch(), do: GenServer.call(__MODULE__, :fetch)

  def account(), do: GenServer.call(__MODULE__, :account)

  def handle_call(:fetch, _, {feats, _} = state), do: {:reply, feats, state}

  def handle_call(:account, _, {_, account} = state), do: {:reply, account, state}

  def handle_info(:poll, state), do: {:noreply, fetch_state(state)}

  defp fetch_state(state) do
    with :ignore <- check_license() do
      case Accounts.account() do
        {:ok, %Account{availableFeatures: %Features{} = feats} = account} -> {feats, account}
        err ->
          Logger.error "Failed to fetch Plural account, keeping last known features: #{inspect(err)}"
          state
      end
    end
  end

  def check_license(license_key \\ nil) do
    with key when is_binary(key) <- Console.conf(:jwt_pub_key),
         signer = Console.License.signer(key),
         jwt when is_binary(jwt) <- Console.conf(:license_key) || license_key,
         {:ok, %{"enterprise" => true}} <- Console.License.verify_and_validate(jwt, signer) do
      Logger.info "Found valid license key at CONSOLE_LICENSE_KEY, bypassing upstream check"
      account = Account.enterprise()
      {account.availableFeatures, account}
    else
      _ -> :ignore
    end
  end
end
