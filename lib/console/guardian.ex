defmodule Console.Guardian do
  use Guardian, otp_app: :console
  import Console.Schema.Stack, only: [is_terminal: 1]
  require Logger
  alias Console.Schema.{User, StackRun, AccessToken.Scope, Devbox, DevboxInstance}
  alias Console.Deployments.Stacks
  alias Console.JWT.Salt
  use Nebulex.Caching

  @ttl :timer.minutes(15)
  @local_cache Console.conf(:local_cache)

  def subject_for_token(%User{id: id}, _claims),
    do: {:ok, "user:#{id}"}
  def subject_for_token(%DevboxInstance{id: id}, _claims),
    do: {:ok, "devbox_instance:#{id}"}
  def subject_for_token(%Devbox{id: id}, _claims),
    do: {:ok, "devbox:#{id}"}
  def subject_for_token(%Console.Federation.Workload{kind: kind, run_id: id}, _claims),
    do: {:ok, "workload:#{kind}:#{id}"}
  def subject_for_token(_, _), do: {:error, :invalid_argument}

  def build_claims(%{} = claims, %User{} = user, opts) do
    user = Console.Services.Rbac.preload(user)
    Map.put(claims, "user.email", user.email)
    |> Map.put("email", user.email)
    |> Map.put("groups", groups(user))
    |> Salt.add(user.id)
    |> internal(opts)
    |> then(& {:ok, &1})
  end
  def build_claims(claims, _, opts), do: {:ok, internal(claims, opts)}

  @internal "plrl.internal"

  @doc """
  The claim marking a jwt the console minted for its own use, reaching a cluster through KAS as itself (see
  `Console.Deployments.Clusters.control_plane/3`).  KAS only lets the console's user (`console@plural.sh`) in with it, so
  a token of that user from anywhere else, an access token, a federated credential's exchange, is refused.
  """
  @spec internal_claim() :: binary
  def internal_claim(), do: @internal

  @doc "Whether a jwt's claims mark it as minted by the console for its own use"
  @spec internal?(map) :: boolean
  def internal?(%{@internal => true}), do: true
  def internal?(_), do: false

  # Only a token minted with `internal: true` carries the claim, whatever the claims it was given ask for, so no other
  # caller can set it, now or later.
  defp internal(claims, opts) do
    case Keyword.get(opts || [], :internal) do
      true -> Map.put(claims, @internal, true)
      _ -> Map.delete(claims, @internal)
    end
  end

  # a user jwt is only valid with the `plrl.salt` claim derived from the build-time salt, see `Console.JWT.Salt`
  def verify_claims(claims, _opts), do: Salt.verify(claims)

  def resource_from_claims(%{"run_id" => run_id} = claims) do
    case Stacks.get_run(run_id) do
      %StackRun{status: s} when not is_terminal(s) ->
        Map.delete(claims, "run_id")
        |> resource_from_claims()
      _ -> {:error, :invalid_token}
    end
  end

  # never a console login: devbox tokens are only accepted, for their scopes, by `Console.Devboxes.Credentials.verify/2`
  def resource_from_claims(%{"typ" => "devbox"}), do: {:error, :invalid_token}

  # nor are workload tokens, which are only accepted by `Console.Federation.Workload.principal/1`
  def resource_from_claims(%{"typ" => "workload"}), do: {:error, :invalid_token}

  def resource_from_claims(%{"sub" => "user:" <> id} = claims) do
    case possibly_cached(id, claims) do
      %User{} = user ->
        Logger.info "user #{user.email} logged in"
        {:ok, add_scopes(user, claims)}
      res ->
        Logger.info "got unexpected fetch_user result #{inspect(res)}"
        {:error, :not_found}
    end
  end
  def resource_from_claims(_claims), do: {:error, :invalid_token}

  def possibly_cached(id, %{"cached" => true}), do: cached_fetch_user(id)
  def possibly_cached(id, _), do: fetch_user(id)

  @doc """
  Fetches a user and their bindings, reusing them for up to a minute on this node, so changes to a
  user (including deactivation) can take that long to reach their requests.
  """
  def fetch_user(id) do
    Console.Cache.fetch_or_store(@local_cache, {:login_user, id}, fn ->
      Console.Repo.get(User, id)
      |> Console.Services.Rbac.preload()
    end, ttl: :timer.minutes(1), negative_ttl: :timer.minutes(1))
  end

  def add_scopes(%User{} = user, %{"scopes" => [_ | _] = scopes}) do
    %{user | scopes: Enum.map(scopes, & %Scope{api: &1})}
  end
  def add_scopes(user, _), do: user

  @decorate cacheable(cache: Console.Cache, key: {:login, id}, opts: [ttl: @ttl, match: &allow/1])
  def cached_fetch_user(id), do: fetch_user(id)

  def allow(%User{}), do: true
  def allow(_), do: false

  defp groups(%User{groups: [_ | _] = groups}), do: Enum.map(groups, & &1.name)
  defp groups(_), do: []
end
