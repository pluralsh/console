defmodule Console.Federation.Mgmt do
  @moduledoc """
  Federated identity for the console controller of this console's management cluster, replacing the static
  console@plural.sh token it used to be given.

  Every console is seeded with one `mgmt: true` `Console.Schema.FederatedCredential` for the user the controller acts as
  (`user_email/0`, its `--impersonate-user`, console@plural.sh by default), pinned to the controller's service account
  (`subject/0`, inferred from the chart) and audience.  Its keys are read from the management
  cluster's own apiserver, never from anything a caller supplies: directly when the console runs in that cluster, or
  through KAS when the management cluster is a separate, bring your own cloud cluster.  The issuer is pinned the same way,
  from the apiserver's discovery document.  Keys are cached on the credential, and fetched again when a token names one
  the cache doesn't have, which is how service account key rotation is picked up, no more than once per
  `@refresh_interval`.
  """
  use Console.Services.Base
  require Logger
  alias Console.Federation.Keys
  alias Console.Deployments.Clusters
  alias Console.Services.Users
  alias Console.Schema.{FederatedCredential, Cluster, User}

  @audience "plural-console"
  @refresh_interval 60
  @fetch_timeout :timer.seconds(10)
  # a group the deployment operator chart binds to system:service-account-issuer-discovery, see `fetch/1`
  @discovery_group "plural:service-account-issuer-discovery"
  @placeholder_issuer "kubernetes:management-cluster"

  @type error :: {:error, binary}

  def audience(), do: @audience
  def discovery_group(), do: @discovery_group

  @doc "The service account the console controller runs as, `system:serviceaccount:<ns>:<name>`, if configured"
  @spec subject() :: binary | nil
  def subject(), do: Console.conf(:mgmt_controller_subject)

  @doc "The user the console controller acts as, its `--impersonate-user`, console@plural.sh by default"
  @spec user_email() :: binary
  def user_email(), do: Console.conf(:mgmt_controller_user) || "console@plural.sh"

  @doc "The credential of the user the console controller acts as by default"
  @spec credential() :: FederatedCredential.t | nil
  def credential(), do: credential(user_email())

  @doc "The management credential for the user with this email, if the controller may act as them"
  @spec credential(binary) :: FederatedCredential.t | nil
  def credential(email) when is_binary(email),
    do: Repo.one(FederatedCredential.mgmt() |> FederatedCredential.for_email(email))

  @doc """
  Seeds the management credential, or updates it if the controller's service account changed.  Idempotent, and a no-op on a
  console that isn't told which service account its controller runs as.
  """
  @spec seed() :: {:ok, FederatedCredential.t | nil} | error
  def seed() do
    case {subject(), Users.get_user_by_email(user_email())} do
      {sub, %User{id: user_id}} when is_binary(sub) and sub != "" ->
        (credential() || %FederatedCredential{issuer: @placeholder_issuer})
        |> FederatedCredential.mgmt_changeset(%{
          user_id: user_id,
          aud: @audience,
          claims_like: %{"sub" => Regex.escape(sub)},
          scopes: [],
          jwks_source: :kubernetes
        })
        |> Repo.insert_or_update()
      _ -> {:ok, nil}
    end
  end

  @doc """
  Lets the console controller act as another user, one a NamespaceCredentials reconciles its namespaces as.  It is the same
  credential the controller has for itself, pinned to the controller's service account and audience with keys read from
  the management cluster, only for a different user and with the `scopes` its tokens are limited to.  Idempotent, and only
  an admin may ask, the controller being one.
  """
  @spec ensure(User.t, binary, [binary] | nil) :: {:ok, FederatedCredential.t} | error
  def ensure(%User{roles: %{admin: true}}, email, scopes) when is_binary(email) do
    with {:sub, sub} when is_binary(sub) and sub != "" <- {:sub, subject()},
         %User{id: user_id} <- Users.get_user_by_email(email) || {:error, "no user with email #{email}"} do
      (credential(email) || %FederatedCredential{issuer: @placeholder_issuer})
      |> FederatedCredential.mgmt_changeset(%{
        user_id: user_id,
        aud: @audience,
        claims_like: %{"sub" => Regex.escape(sub)},
        scopes: scopes || [],
        jwks_source: :kubernetes
      })
      |> Repo.insert_or_update()
      |> case do
        {:ok, cred} -> {:ok, cred}
        {:error, %Ecto.Changeset{} = cs} -> {:error, "could not save the management credential: #{inspect(cs.errors)}"}
      end
    else
      {:sub, _} -> {:error, "this console isn't told which service account its controller runs as"}
      {:error, _} = err -> err
    end
  end
  def ensure(_, _, _), do: {:error, "forbidden"}

  @doc "Stops the console controller acting as a user.  Its own user stays, that is the controller's way in."
  @spec remove(User.t, binary) :: {:ok, FederatedCredential.t | nil} | error
  def remove(%User{roles: %{admin: true}}, email) when is_binary(email) do
    case {email == user_email(), credential(email)} do
      {true, _} -> {:error, "the controller's own credential can't be removed"}
      {_, %FederatedCredential{} = cred} -> Repo.delete(cred)
      _ -> {:ok, nil}
    end
  end
  def remove(_, _), do: {:error, "forbidden"}

  @doc """
  Exchanges a service account token of the console controller for a console@plural.sh token, if `email` is the console bot's
  and a management credential exists.  `:skip` otherwise, so the generic exchange applies.
  """
  @spec exchange(binary, binary) :: {:ok, FederatedCredential.t, map} | :skip | error
  def exchange(token, email) when is_binary(email) do
    case credential(email) do
      %FederatedCredential{} = cred -> verify(Repo.preload(cred, [:user]), token)
      _ -> :skip
    end
  end
  def exchange(_, _), do: :skip

  # the credential is bound to the user it was seeded for, so changing the configured user takes a reseed
  defp verify(%FederatedCredential{} = cred, token) do
    with {:ok, cred} <- ensure_keys(cred),
         {:ok, claims} <- verify_or_refresh(cred, token),
         :ok <- check_issuer(cred, claims),
         {:ok, _} <- Keys.bound_identity(claims),
         true <- FederatedCredential.allow?(cred, claims) || {:error, "token is not the console controller's"} do
      {:ok, cred, claims}
    end
  end

  defp ensure_keys(%FederatedCredential{jwks: [_ | _]} = cred), do: {:ok, cred}
  defp ensure_keys(cred), do: refresh(cred)

  defp verify_or_refresh(cred, token) do
    case Keys.verify(token, cred.jwks, @audience) do
      {:error, "unknown signing key"} -> retry_with_fresh_keys(cred, token)
      res -> res
    end
  end

  # a token signed with a key we haven't seen is the first sign of a rotation, so the keys are fetched again, rate limited so
  # junk tokens can't make the console hammer the apiserver
  defp retry_with_fresh_keys(cred, token) do
    case stale?(cred) do
      true ->
        with {:ok, cred} <- refresh(cred),
          do: Keys.verify(token, cred.jwks, @audience)
      false -> {:error, "unknown signing key"}
    end
  end

  defp stale?(%FederatedCredential{jwks_fetched_at: nil}), do: true
  defp stale?(%FederatedCredential{jwks_fetched_at: at}),
    do: DateTime.diff(DateTime.utc_now(), at, :second) >= @refresh_interval

  # the issuer comes from the apiserver's own discovery document, so a token can't name its way in
  defp check_issuer(%FederatedCredential{issuer: iss}, %{"iss" => iss}) when iss != @placeholder_issuer, do: :ok
  defp check_issuer(_, _), do: {:error, "token issuer is not the management cluster's"}

  @doc "Fetches the management cluster's keys and issuer and caches them on the credential"
  @spec refresh(FederatedCredential.t) :: {:ok, FederatedCredential.t} | error
  def refresh(%FederatedCredential{jwks_source: :static} = cred), do: {:ok, cred}
  def refresh(%FederatedCredential{} = cred) do
    with {:ok, issuer, keys} <- fetch(cred) do
      cred
      |> FederatedCredential.mgmt_changeset(%{issuer: issuer, jwks: keys, jwks_fetched_at: DateTime.utc_now()})
      |> Repo.update()
      |> case do
        {:ok, cred} -> {:ok, cred}
        {:error, _} -> {:error, "could not cache the management cluster's keys"}
      end
    end
  end

  defp fetch(_) do
    with {:ok, server} <- control_plane(),
         {:ok, %{"issuer" => issuer}} when is_binary(issuer) <- get(server, "/.well-known/openid-configuration"),
         {:ok, jwks} <- get(server, "/openid/v1/jwks"),
         {:ok, keys} <- Keys.sanitize(jwks) do
      {:ok, issuer, keys}
    else
      {:ok, _} -> {:error, "the management cluster's discovery document has no issuer"}
      {:error, msg} = err when is_binary(msg) ->
        Logger.error("could not fetch the management cluster's service account keys: #{msg}")
        err
      err ->
        Logger.error("could not fetch the management cluster's service account keys: #{inspect(err)}")
        {:error, "could not fetch the management cluster's service account keys"}
    end
  end

  # in cluster, the console's own service account may read the issuer discovery endpoints.  Through KAS the request is
  # made as the console bot, which only may because the deployment operator chart binds @discovery_group to
  # system:service-account-issuer-discovery: by default only service accounts can read them.  The jwks is always read from
  # the apiserver's own path, the discovery document's jwks_uri is usually an address only reachable in cluster.
  defp control_plane() do
    case Clusters.local_cluster() do
      %Cluster{self: true} = cluster ->
        case Console.cloud?() do
          false -> {:ok, Kazan.Server.in_cluster()}
          true -> kas(cluster)
        end
    end
  rescue
    Ecto.NoResultsError -> {:error, "there is no management cluster"}
  end

  defp kas(cluster) do
    with %User{} = bot <- Users.console() || {:error, "no console bot"},
         bot = %{bot | groups: [%Console.Schema.Group{name: @discovery_group}]},
         %Kazan.Server{} = server <- Clusters.control_plane(%{cluster | self: false}, bot),
      do: {:ok, server}
  end

  defp get(%Kazan.Server{} = server, path) do
    headers = [{"Accept", "application/json, application/jwk-set+json"} | auth(server.auth)]
    opts = [ssl: ssl(server), recv_timeout: @fetch_timeout, timeout: @fetch_timeout]

    case HTTPoison.get(server.url <> path, headers, opts) do
      {:ok, %HTTPoison.Response{status_code: 200, body: body}} -> Jason.decode(body)
      {:ok, %HTTPoison.Response{status_code: code}} -> {:error, "#{path} returned #{code}"}
      {:error, %HTTPoison.Error{reason: reason}} -> {:error, "#{path} failed: #{inspect(reason)}"}
    end
  end

  defp auth(%Kazan.Server.TokenAuth{token: token}), do: [{"Authorization", "Bearer #{token}"}]
  defp auth(_), do: []

  # mirrors what Kazan does for its own requests
  defp ssl(%Kazan.Server{} = server) do
    verify = if server.insecure_skip_tls_verify, do: [verify: :verify_none], else: []
    ca =
      case server.ca_cert do
        nil -> []
        certs when is_list(certs) -> [cacerts: certs, verify: :verify_peer]
        cert -> [cacerts: [cert], verify: :verify_peer]
      end

    verify ++ ca ++ hostname(server)
  end

  defp hostname(%Kazan.Server{in_cluster: true, url: url}) do
    host = to_charlist(URI.parse(url).host)
    {ref_ids, sni} =
      case :inet.parse_address(host) do
        {:ok, ip} -> {[{:ip, ip}], :disable}
        {:error, _} -> {[{:dns_id, host}], host}
      end

    [verify_fun: {&verify_host/3, ref_ids}, server_name_indication: sni]
  end
  defp hostname(_), do: []

  defp verify_host(_, {:bad_cert, reason}, _), do: {:fail, reason}
  defp verify_host(_, {:extension, _}, ref_ids), do: {:unknown, ref_ids}
  defp verify_host(_, :valid, ref_ids), do: {:valid, ref_ids}
  defp verify_host(cert, :valid_peer, ref_ids) do
    case :public_key.pkix_verify_hostname(cert, ref_ids) do
      true -> {:valid, ref_ids}
      false -> {:fail, :hostname_check_failed}
    end
  end
end
