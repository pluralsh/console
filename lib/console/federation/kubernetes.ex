defmodule Console.Federation.Kubernetes do
  @moduledoc """
  Federated credentials for a kubernetes service account (`Console.Schema.FederatedCredential`'s `kubernetes`): the
  account's projected token is exchanged for a console token of the credential's user, as any federated credential's is.

  What sets them apart is where the keys verifying the token come from.  They are the cluster's own, read from its
  apiserver, and always through KAS, whether it is the management cluster or not.  The cluster is the one the credential
  names, so the issuer is pinned the same way, from the apiserver's discovery document: a token can't name its way in by
  claiming an issuer.  Keys are cached on the credential and fetched again when a token names one the cache doesn't have,
  which is how a service account key rotation is picked up, no more than once per `@refresh_interval`.

  The root management credential of the console controller is a credential of its own, see `Console.Federation.Mgmt`.
  """
  require Logger
  alias Console.Repo
  alias Console.Federation.{Keys, Mgmt}
  alias Console.Deployments.Clusters
  alias Console.Services.Users
  alias Console.Schema.{Cluster, FederatedCredential, User}

  @refresh_interval 60
  @fetch_timeout :timer.seconds(10)

  @type error :: {:error, binary}

  @doc """
  Verifies a token against a credential: signed by the cluster's keys, issued by the cluster, and for the service account
  the credential names.  Returns the token's claims.
  """
  @spec verify(FederatedCredential.t, binary) :: {:ok, map} | error
  def verify(%FederatedCredential{kubernetes: %{namespace: ns, service_account: sa}} = cred, token) do
    with {:ok, cred} <- ensure_keys(cred),
         {:ok, claims} <- verify_or_refresh(cred, token),
         :ok <- check_issuer(cred, claims),
         {:ok, %{namespace: ^ns, service_account: ^sa}} <- bound(claims) do
      {:ok, claims}
    end
  end
  def verify(_, _), do: {:error, "not a kubernetes credential"}

  defp bound(claims) do
    case Keys.bound_identity(claims) do
      {:ok, _} = res -> res
      _ -> {:error, "token is not a service account's"}
    end
  end

  defp ensure_keys(%FederatedCredential{jwks: [_ | _]} = cred), do: {:ok, cred}
  defp ensure_keys(cred), do: refresh(cred)

  defp verify_or_refresh(%FederatedCredential{} = cred, token) do
    case Keys.verify(token, cred.jwks, audience(cred, token)) do
      {:error, "unknown signing key"} -> retry_with_fresh_keys(cred, token)
      res -> res
    end
  end

  # the credential's audience pins the token's when it has one, otherwise whatever the token was minted for
  defp audience(%FederatedCredential{aud: aud}, _) when is_binary(aud) and aud != "", do: aud
  defp audience(_, token) do
    with {:ok, %{"aud" => aud}} <- Joken.peek_claims(token),
         [aud | _] <- List.wrap(aud) do
      aud
    else
      _ -> ""
    end
  end

  # a token signed with a key we haven't seen is the first sign of a rotation, so the keys are fetched again, rate limited
  # so junk tokens can't make the console hammer the apiserver
  defp retry_with_fresh_keys(cred, token) do
    case stale?(cred) do
      true ->
        with {:ok, cred} <- refresh(cred),
          do: Keys.verify(token, cred.jwks, audience(cred, token))
      false -> {:error, "unknown signing key"}
    end
  end

  defp stale?(%FederatedCredential{jwks_fetched_at: nil}), do: true
  defp stale?(%FederatedCredential{jwks_fetched_at: at}),
    do: DateTime.diff(DateTime.utc_now(), at, :second) >= @refresh_interval

  defp check_issuer(%FederatedCredential{issuer: iss}, %{"iss" => iss}) do
    case iss == FederatedCredential.placeholder_issuer() do
      true -> {:error, "token issuer is not the cluster's"}
      false -> :ok
    end
  end
  defp check_issuer(_, _), do: {:error, "token issuer is not the cluster's"}

  @doc "Reads the cluster's keys and issuer through KAS and caches them on the credential"
  @spec refresh(FederatedCredential.t) :: {:ok, FederatedCredential.t} | error
  def refresh(%FederatedCredential{kubernetes: %{cluster_id: cluster_id}} = cred) do
    with {:ok, issuer, keys} <- fetch(cluster_id) do
      cred
      |> FederatedCredential.keys_changeset(%{issuer: issuer, jwks: keys, jwks_fetched_at: DateTime.utc_now()})
      |> Repo.update()
      |> case do
        {:ok, cred} -> {:ok, cred}
        {:error, _} -> {:error, "could not cache the cluster's keys"}
      end
    end
  end

  defp fetch(cluster_id) do
    with {:ok, server} <- kas(cluster_id),
         {:ok, %{"issuer" => issuer}} when is_binary(issuer) <- get(server, "/.well-known/openid-configuration"),
         {:ok, jwks} <- get(server, "/openid/v1/jwks"),
         {:ok, keys} <- Keys.sanitize(jwks) do
      {:ok, issuer, keys}
    else
      {:ok, _} -> {:error, "the cluster's discovery document has no issuer"}
      {:error, msg} = err when is_binary(msg) ->
        Logger.error("could not fetch the keys of cluster #{cluster_id}: #{msg}")
        err
    end
  end

  # always through KAS, the cluster being the management one or not.  The bot is let read the issuer's discovery
  # documents by a group the deployment operator's chart binds to `system:service-account-issuer-discovery`.
  defp kas(cluster_id) do
    with {:cluster, %Cluster{} = cluster} <- {:cluster, Repo.get(Cluster, cluster_id)},
         {:bot, %User{} = bot} <- {:bot, Users.console()},
         bot = %{bot | groups: [%Console.Schema.Group{id: Ecto.UUID.generate(), name: Mgmt.discovery_group()}]},
         %Kazan.Server{} = server <- Clusters.control_plane(%{cluster | self: false}, bot) do
      {:ok, server}
    else
      {:cluster, _} -> {:error, "the credential's cluster no longer exists"}
      {:bot, _} -> {:error, "no console bot"}
      _ -> {:error, "could not reach the cluster"}
    end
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

  defp ssl(%Kazan.Server{insecure_skip_tls_verify: true}), do: [verify: :verify_none]
  defp ssl(_), do: []
end
