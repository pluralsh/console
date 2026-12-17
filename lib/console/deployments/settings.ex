defmodule Console.Deployments.Settings do
  use Console.Services.Base
  use Nebulex.Caching
  import Console.Deployments.Policies
  alias Console.{PubSub, Schema}
  alias Console.Commands.Plural
  alias Console.Services.Users
  alias Console.Federation.Mgmt
  alias Console.Deployments.{AvailableModels, Clusters, Services}

  alias Console.Schema.{
    AgentMigration,
    DeploymentSettings,
    User,
    Project,
    BootstrapToken,
    CloudConnection,
    FederatedCredential
  }

  require Logger

  @agent_vsn File.read!("AGENT_VERSION") |> String.trim()
  @kube_vsn File.read!("KUBE_VERSION") |> String.trim()

  @cache_adapter Console.conf(:cache_adapter)
  @local_adapter Console.conf(:local_cache)
  @ttl :timer.minutes(45)
  @memo_key {__MODULE__, :memoized}

  @type settings_resp :: {:ok, DeploymentSettings.t()} | Console.error()
  @type project_resp :: {:ok, Project.t()} | Console.error()
  @type cloud_connection_resp :: {:ok, CloudConnection.t()} | Console.error()
  @type federated_credential_resp :: {:ok, FederatedCredential.t()} | Console.error()

  @latest_vs_version 3

  def vector_store_version(), do: @latest_vs_version

  @preloads ~w(read_bindings write_bindings git_bindings create_bindings deployer_repository artifact_repository)a

  @spec get_project!(binary) :: Project.t()
  def get_project!(id), do: Repo.get!(Project, id)

  @spec get_project_by_name!(binary) :: Project.t()
  def get_project_by_name!(name), do: Repo.get_by!(Project, name: name)

  @spec get_project_by_name(binary) :: Project.t() | nil
  def get_project_by_name(name), do: Repo.get_by(Project, name: name)

  @spec get_cloud_connection!(binary) :: CloudConnection.t()
  def get_cloud_connection!(id), do: Repo.get!(CloudConnection, id)

  @spec get_cloud_connection_by_name(binary) :: CloudConnection.t() | nil
  def get_cloud_connection_by_name(name), do: Repo.get_by(CloudConnection, name: name)

  @spec get_cloud_connection_by_name!(binary) :: CloudConnection.t()
  def get_cloud_connection_by_name!(name), do: Repo.get_by!(CloudConnection, name: name)

  @spec get_federated_credential!(binary) :: FederatedCredential.t()
  def get_federated_credential!(id), do: Repo.get!(FederatedCredential, id)

  @doc """
  same as `fetch/0` but caches in the process dict
  """
  @spec cached() :: DeploymentSettings.t() | nil
  def cached(), do: Console.Cache.process_cache(:settings, &fetch/0)

  @doc """
  same as `fetch_consistent/0` but caches in a node-local ets table
  """
  @decorate cacheable(
              cache: @local_adapter,
              key: :deployment_settings_local,
              opts: [ttl: :timer.minutes(10)]
            )
  def local_cached(), do: fetch_consistent()

  @doc """
  Fetches and caches the global deployment settings object, preloads also fetched along the way
  """
  @spec fetch() :: DeploymentSettings.t() | nil
  def fetch() do
    case Process.get(@memo_key) do
      {:ok, settings} -> settings
      :pending ->
        settings = fetch_shared()
        Process.put(@memo_key, {:ok, settings})
        settings
      _ -> fetch_shared()
    end
  end

  @decorate cacheable(cache: @cache_adapter, key: :deployment_settings, opts: [ttl: @ttl])
  defp fetch_shared(), do: fetch_consistent()

  @doc """
  Runs `fun` with `fetch/0` pinned to at most one lookup of the shared cache, which can be a cross-node
  call.  The lookup is lazy, so `fun` pays nothing unless something in it actually reads the settings.
  Meant for hot loops evaluating many policies at once, like fanning a subscription event out to every
  subscriber.  The pin only lasts for `fun`, so never wrap writes to the settings in it.
  """
  @spec memoize((-> result)) :: result when result: term
  def memoize(fun) when is_function(fun, 0) do
    case Process.get(@memo_key) do
      nil ->
        Process.put(@memo_key, :pending)
        try do
          fun.()
        after
          Process.delete(@memo_key)
        end
      _ -> fun.()
    end
  end

  def available_models(), do: fetch() |> AvailableModels.list()

  @doc """
  The latest known k8s version
  """
  @spec kube_vsn() :: binary
  def kube_vsn(), do: @kube_vsn

  @doc """
  The configured compliant kubernetes version, defaults to latest - 1
  """
  @spec compliant_vsn() :: binary
  def compliant_vsn() do
    %{major: maj, minor: min} = Version.parse!("#{kube_vsn()}.0")
    "#{maj}.#{min - 1}"
  end

  @doc """
  The git ref to use for new agents on clusters
  """
  @spec agent_ref() :: binary
  def agent_ref(), do: "refs/tags/agent-#{@agent_vsn}"

  @doc """
  The semver version of the current agent chart
  """
  @spec agent_vsn() :: binary
  def agent_vsn(), do: @agent_vsn

  @doc """
  Local file containing the valid, working agent chart tarball
  """
  @spec agent_chart() :: binary
  def agent_chart(), do: Path.join(:code.priv_dir(:console), "agent-chart.tgz")

  @doc """
  Local agent chart tarball with its contents rooted for service rendering
  """
  @spec agent_service_chart() :: binary
  def agent_service_chart(), do: Path.join(:code.priv_dir(:console), "agent-service-chart.tgz")

  @doc "same as fetch/0 but always reads from db"
  def fetch_consistent() do
    Console.Repo.get_by(DeploymentSettings, name: "global")
    |> Console.Repo.preload(@preloads)
  end

  @doc """
  Fetches the configured global helm values for deployment agents (useful for things like unified pod labeling)
  """
  @spec agent_helm_values() :: binary | nil
  def agent_helm_values() do
    case fetch_consistent() do
      %DeploymentSettings{agent_helm_values: vs} when is_binary(vs) and byte_size(vs) > 0 -> vs
      _ -> nil
    end
  end

  def create_default_project() do
    start_transaction()
    |> add_operation(:project, fn _ ->
      Project.changeset(%Project{}, %{
        name: Console.conf(:default_project_name),
        description: "initial project created by plural",
        default: true
      })
      |> Repo.insert()
    end)
    |> add_operation(:clusters, fn %{project: proj} ->
      Schema.Cluster
      |> Repo.update_all(set: [project_id: proj.id])
      |> ok()
    end)
    |> add_operation(:stacks, fn %{project: proj} ->
      Schema.Stack
      |> Repo.update_all(set: [project_id: proj.id])
      |> ok()
    end)
    |> add_operation(:pipelines, fn %{project: proj} ->
      Schema.Pipeline
      |> Repo.update_all(set: [project_id: proj.id])
      |> ok()
    end)
    |> execute()
  end

  def default_project!(), do: Repo.get_by(Project, default: true)

  def add_project_id(attrs, %User{bootstrap: %BootstrapToken{project_id: pid}}),
    do: Map.put(attrs, :project_id, pid)

  def add_project_id(attrs, _), do: add_project_id(attrs)

  def add_project_id(%{project_id: id} = attrs) when is_binary(id) and byte_size(id) > 0,
    do: attrs

  def add_project_id(attrs) do
    proj = default_project!()
    Map.put(attrs, :project_id, proj.id)
  end

  @doc """
  Creates a new project, fails if no perms
  """
  @spec create_project(map, User.t()) :: project_resp
  def create_project(attrs, %User{} = user) do
    with {:ok, _} <- Clusters.authorize_allow_agents(attrs, nil, user) do
      %Project{}
      |> Project.changeset(attrs)
      |> allow(user, :create)
      |> when_ok(:insert)
    end
  end

  @doc """
  Updates a project in place, fails if no perms
  """
  @spec update_project(map, binary, User.t()) :: project_resp
  def update_project(attrs, id, %User{} = user) do
    get_project!(id)
    |> Repo.preload([:read_bindings, :write_bindings])
    |> allow(user, :write)
    |> when_ok(fn project ->
      with {:ok, _} <- Clusters.authorize_allow_agents(attrs, project, user),
        do: Project.changeset(project, attrs)
    end)
    |> when_ok(:update)
  end

  @doc """
  It will delete a repository if it's not currently in use
  """
  @spec delete_project(binary, User.t()) :: project_resp
  def delete_project(id, %User{} = user) do
    try do
      get_project!(id)
      |> Repo.preload([:read_bindings, :write_bindings])
      |> Project.changeset()
      |> allow(user, :write)
      |> when_ok(:delete)
      |> notify(:delete, user)
    rescue
      # foreign key constraint violated
      _ -> {:error, "could not delete project"}
    end
  end

  @doc """
  modifies rbac settings for this project
  """
  @spec project_rbac(map, binary, User.t()) :: project_resp
  def project_rbac(attrs, project_id, %User{} = user) do
    get_project!(project_id)
    |> Repo.preload([:read_bindings, :write_bindings])
    |> allow(user, :write)
    |> when_ok(&Project.rbac_changeset(&1, attrs))
    |> when_ok(:update)
    |> notify(:update, user)
  end

  @doc """
  creates an instance of the deployment settings object, only used in init
  """
  @spec create(map) :: settings_resp
  def create(attrs) do
    %DeploymentSettings{name: "global"}
    |> DeploymentSettings.changeset(attrs)
    |> Console.Repo.insert()
  end

  @doc """
  Sets the onboarded status to true for this instance
  """
  @spec onboarded() :: settings_resp
  @decorate cache_evict(cache: @cache_adapter, key: :deployment_settings)
  def onboarded() do
    fetch_consistent()
    |> DeploymentSettings.onboarded_changeset(%{onboarded: true})
    |> Repo.update()
  end

  @doc """
  Updates global deployment settings and busts cache
  """
  @spec vector_store_initialized() :: settings_resp
  @decorate cache_evict(cache: @cache_adapter, key: :deployment_settings)
  def vector_store_initialized() do
    fetch_consistent()
    |> Ecto.Changeset.change(%{
      ai: %{vector_store: %{initialized: true, version: vector_store_version()}}
    })
    |> Repo.update()
  end

  @doc """
  Sets the vector store to uninitialized
  """
  @spec vector_store_uninitialized() :: settings_resp
  @decorate cache_evict(cache: @cache_adapter, key: :deployment_settings)
  def vector_store_uninitialized() do
    fetch_consistent()
    |> Ecto.Changeset.change(%{ai: %{vector_store: %{initialized: false}}})
    |> Repo.update()
  end

  @doc """
  Updates global deployment settings and busts cache
  """
  @spec update(map, User.t()) :: settings_resp
  @decorate cache_evict(cache: @cache_adapter, key: :deployment_settings)
  def update(attrs, %User{} = user) do
    start_transaction()
    |> add_operation(:auth, fn _ ->
      fetch_consistent()
      |> allow(user, :write)
    end)
    |> add_operation(:update, fn %{auth: auth} ->
      auth
      |> Repo.preload(@preloads)
      |> DeploymentSettings.changeset(attrs)
      |> Repo.update()
    end)
    |> add_operation(:migration, fn
      %{update: %{helm_changed: h, version_changed: v} = settings} when h == true or v == true ->
        migration_attrs(%{}, settings)
        |> Clusters.insert_agent_migration(user)

      _ ->
        {:ok, nil}
    end)
    |> execute()
    |> case do
      # announced only after the commit, so applying the migration reads the new settings
      {:ok, %{update: settings, migration: %AgentMigration{} = migration}} ->
        handle_notify(PubSub.AgentMigrationCreated, migration, actor: user)
        {:ok, settings}

      {:ok, %{update: settings}} ->
        {:ok, settings}

      err ->
        err
    end
    |> notify(:update, user)
  end

  @doc """
  Will upsert a cloud connection, fails if a user isn't an admin
  """
  @spec upsert_cloud_connection(map, User.t()) :: cloud_connection_resp
  def upsert_cloud_connection(%{name: name} = attrs, %User{} = user) do
    case get_cloud_connection_by_name(name) do
      %CloudConnection{} = conn -> Repo.preload(conn, [:read_bindings])
      nil -> %CloudConnection{}
    end
    |> CloudConnection.changeset(attrs)
    |> allow(user, :write)
    |> when_ok(&Repo.insert_or_update/1)
  end

  @doc """
  Updates a cloud connection in place, fails if a user isn't an admin
  """
  @spec update_cloud_connection(map, binary, User.t()) :: cloud_connection_resp
  def update_cloud_connection(attrs, id, %User{} = user) do
    get_cloud_connection!(id)
    |> Repo.preload([:read_bindings])
    |> allow(user, :write)
    |> when_ok(&CloudConnection.changeset(&1, attrs))
    |> when_ok(:update)
  end

  @doc """
  Deletes a cloud connection, fails if a user isn't an admin
  """
  @spec delete_cloud_connection(binary, User.t()) :: cloud_connection_resp
  def delete_cloud_connection(id, %User{} = user) do
    get_cloud_connection!(id)
    |> allow(user, :write)
    |> when_ok(:delete)
  end

  @doc """
  Creates a new federated credential, fails if a user isn't an admin
  """
  @spec create_federated_credential(map, User.t()) :: federated_credential_resp
  def create_federated_credential(attrs, %User{} = user) do
    %FederatedCredential{}
    |> FederatedCredential.changeset(attrs)
    |> allow(user, :write)
    |> when_ok(:insert)
  end

  @doc """
  Updates a federated credential, fails if a user isn't an admin
  """
  @spec update_federated_credential(map, binary, User.t()) :: federated_credential_resp
  def update_federated_credential(attrs, id, %User{} = user) do
    case get_federated_credential!(id) do
      %FederatedCredential{mgmt: true} -> {:error, "the management cluster credential is managed by the console"}
      cred -> do_update_federated_credential(cred, attrs, user)
    end
  end

  defp do_update_federated_credential(cred, attrs, user) do
    cred
    |> FederatedCredential.changeset(attrs)
    |> allow(user, :write)
    |> when_ok(:update)
  end

  @doc """
  Deletes a federated credential, fails if a user isn't an admin
  """
  @spec delete_federated_credential(binary, User.t()) :: federated_credential_resp
  def delete_federated_credential(id, %User{} = user) do
    get_federated_credential!(id)
    |> allow(user, :write)
    |> when_ok(:delete)
  end

  @doc """
  Validates a given jwt and verifies if a federated credential exists for the specified user to exchange for a console-validated jwt.

  Trust is checked before any issuer metadata is fetched: an unknown email or an
  issuer with no credential for that user returns an error and does not make an
  outbound request. Unknown emails return the same error as a credential miss so
  the exchange endpoint cannot be used to enumerate registered users.
  """
  @spec exchange_token(binary, binary) :: {:ok, binary} | Console.error()
  def exchange_token(token, email) do
    with {:token, {:ok, %{"iss" => issuer, "aud" => aud} = claims}} <- {:token, Joken.peek_claims(token)},
         {:token, {:ok, client_id}} <- {:token, client_id(aud)},
         {:user, {:ok, user}} <- {:user, fetch_exchange_user(email)},
         {:credential, [_ | _] = credentials} <-
           {:credential, credentials_for(user, issuer, aud) ++ kubernetes_credentials(user, claims) ++ Mgmt.candidates(user, claims)},
         {:validate, {:ok, matched}} <- {:validate, matching_credentials(token, issuer, client_id, credentials)} do
      matched
      |> granted_scopes()
      |> then(&sign_token(user, &1))
    else
      {:token, _} ->
        {:error, "invalid jwt format, must include iss and aud claims"}

      {:user, _} ->
        no_credential(email)

      {:credential, _} ->
        no_credential(email)

      {:validate, {:config, _} = res} ->
        Logger.error("failed to fetch issuer configuration: #{inspect(res)}")
        {:error, "invalid issuer url from jwt"}

      {:validate, {:error, :no_match}} ->
        no_credential(email)

      {:validate, _} = res ->
        Logger.error("failed to validate jwt: #{inspect(res)}")
        {:error, "could not validate jwt"}
    end
  end

  # The credentials a token satisfies.  A credential with its own keys (an issuer with no discovery document the console
  # can reach) is only satisfied by a token its own keys signed, so holding one credential's signing key can never earn
  # another credential's scopes.  The rest share the issuer's published keys.
  defp matching_credentials(token, issuer, client_id, credentials) do
    {mgmt, credentials} = Enum.split_with(credentials, & &1.mgmt)
    {kubernetes, credentials} = Enum.split_with(credentials, & &1.jwks_source == :kubernetes)
    {static, discovered} = Enum.split_with(credentials, & &1.jwks_source == :static)

    static_matches =
      Enum.filter(static, fn cred ->
        case Console.Federation.Keys.verify(token, cred.jwks || [], cred.aud || client_id) do
          {:ok, claims} -> claims_match?(cred, claims)
          _ -> false
        end
      end)

    # a service account's token is verified with its cluster's keys, which the console reads through KAS
    own_matches =
      static_matches ++
        mgmt_matches(mgmt, token) ++
        Enum.filter(kubernetes, fn cred ->
          case Console.Federation.Kubernetes.verify(cred, token) do
            {:ok, claims} -> claims_match?(cred, claims)
            _ -> false
          end
        end)

    # each source stands on its own: an unreachable issuer doesn't fail a token a credential's own keys verified
    case {own_matches, discovered_matches(token, issuer, client_id, discovered)} do
      {_, {:ok, [_ | _] = found}} -> {:ok, own_matches ++ found}
      {[_ | _], _} -> {:ok, own_matches}
      {[], {:ok, []}} -> {:error, :no_match}
      {[], err} -> err
    end
  end

  # the console controller of the management cluster, see `Console.Federation.Mgmt`
  defp mgmt_matches(creds, token) do
    Enum.filter(creds, fn cred ->
      case Mgmt.verify(cred, token) do
        {:ok, _, _} -> true
        {:error, msg} ->
          Logger.error("failed to exchange a management cluster token: #{msg}")
          false
      end
    end)
  end

  defp discovered_matches(_, _, _, []), do: {:ok, []}
  defp discovered_matches(token, issuer, client_id, credentials) do
    with {:ok, claims} <- validate_discovered(token, issuer, client_id),
      do: {:ok, Enum.filter(credentials, &claims_match?(&1, claims))}
  end

  defp claims_match?(cred, claims) do
    FederatedCredential.audience_allowed?(cred, claims["aud"]) and FederatedCredential.allow?(cred, claims)
  end

  defp validate_discovered(token, issuer, client_id) do
    with {:config, {:ok, {conf, jwks}}} <- {:config, issuer_configuration(issuer)} do
      opts = %{client_jwks: JOSE.JWK.generate_key(16)}
      ctx = Oidcc.ClientContext.from_manual(conf, jwks, client_id, "dummy_secret", opts)
      opts = %{signing_algs: ctx.provider_configuration.id_token_signing_alg_values_supported}
      Oidcc.Token.validate_jwt(token, ctx, opts)
    end
  end

  # `aud` may be a single string or a list (kubernetes service account tokens always use a list).
  # oidcc only checks that the token's audience contains the client id we hand it, so deriving
  # that id from the token itself accepts every audience. A credential's `aud`, when set, is
  # what actually pins the audience. See `FederatedCredential.audience_allowed?/2`.
  defp client_id(aud) when is_binary(aud), do: {:ok, aud}
  defp client_id([aud | _]) when is_binary(aud), do: {:ok, aud}
  defp client_id(_), do: :error

  defp fetch_exchange_user(email) do
    {:ok, Users.cached_user_by_email!(email)}
  rescue
    Ecto.NoResultsError -> :error
  end

  # Issuer trust is resolved before `issuer_configuration/1`, so an untrusted issuer never
  # triggers a fetch of its discovery document or jwks. Credentials that pin `aud` and do
  # not match the token audience are dropped here for the same reason.
  defp credentials_for(%User{id: user_id}, issuer, aud) do
    FederatedCredential.for_issuer(issuer)
    |> FederatedCredential.for_user(user_id)
    |> FederatedCredential.not_mgmt()
    |> FederatedCredential.not_kubernetes()
    |> Repo.all()
    |> Enum.filter(&FederatedCredential.audience_allowed?(&1, aud))
  end

  # A service account's credential has no issuer until the console has read it from the cluster, so it isn't found by
  # the token's.  Only the ones the token's claims could satisfy are considered, so a token can't make the console read
  # the keys of every cluster a user has a credential for.
  defp kubernetes_credentials(%User{id: user_id}, claims) do
    FederatedCredential.for_user(user_id)
    |> FederatedCredential.kubernetes()
    |> Repo.all()
    |> Enum.filter(&(FederatedCredential.audience_allowed?(&1, claims["aud"]) and FederatedCredential.allow?(&1, claims)))
  end

  # no scopes means unrestricted, so the management credential (the controller's own identity, which seeds with none) must not
  # be narrowed by an ordinary credential that happens to match the same token
  defp granted_scopes(matched) do
    case Enum.any?(matched, & &1.mgmt) do
      true -> []
      false -> matched |> Enum.flat_map(&(&1.scopes || [])) |> Enum.uniq()
    end
  end

  defp no_credential(email),
    do: {:error, "no federated credentials for #{email} match jwt claims"}

  defp sign_token(user, scopes) do
    case Console.Guardian.encode_and_sign(user, %{"scopes" => scopes}, ttl: {1, :hour}) do
      {:ok, token, _} -> {:ok, token}
      {:error, _} -> {:error, "failed to generate jwt for #{user.email}"}
    end
  end

  @quirks %{
    quirks: %{
      allow_issuer_mismatch: true,
      document_overrides: %{
        # needed for atypical oidc implementations like Github's
        "authorization_endpoint" => "https://example.com/ignore/oauth/authorize",
        # kubernetes service account issuers don't publish scopes, which oidcc requires (with openid
        # included); we only validate jwts against the issuer's jwks, so the value is never used
        "scopes_supported" => ["openid"]
      }
    }
  }

  @doc """
  Fetches (and caches) the issuer configuration + jwks from the issuer url
  """
  def issuer_configuration(issuer),
    do: Console.OIDC.ProviderConfiguration.fetch(issuer, @quirks)

  @doc false
  def issuer_quirks(), do: @quirks

  @decorate cache_evict(cache: @cache_adapter, key: :deployment_settings)
  def update(attrs) do
    fetch_consistent()
    |> DeploymentSettings.changeset(attrs)
    |> Repo.update()
  end

  @spec enable(User.t()) :: settings_resp
  @decorate cache_evict(cache: @cache_adapter, key: :deployment_settings)
  def enable(%User{} = user) do
    case fetch() do
      %DeploymentSettings{enabled: true} = enabled -> {:ok, enabled}
      settings -> do_enable(settings, user)
    end
  end

  def migrate_agents() do
    case Console.ClusterRing.node(:agent_migrations) do
      leader when leader == node() -> do_migrate_agents()
      _ -> {:error, "ignoring agent updates on non-leader node"}
    end
  end

  defp do_migrate_agents() do
    vsn = agent_ref()

    case fetch_consistent() do
      %DeploymentSettings{manage_agents: true, agent_version: ^vsn} = settings -> {:ok, settings}
      %DeploymentSettings{manage_agents: true} = settings -> migrate_agents(settings, vsn)
      _ -> {:error, "ignoring agent updates"}
    end
  end

  defp migrate_agents(%DeploymentSettings{} = settings, vsn) do
    bot = %{Users.get_bot!("console") | roles: %{admin: true}}

    start_transaction()
    |> add_operation(:settings, fn _ ->
      DeploymentSettings.changeset(settings, %{agent_version: vsn})
      |> Repo.update()
    end)
    |> add_operation(:migration, fn _ ->
      Clusters.insert_agent_migration(%{name: vsn, ref: vsn}, bot)
    end)
    |> execute()
    |> case do
      # announced only after the commit, so applying the migration reads the new agent version
      {:ok, %{settings: settings, migration: migration}} ->
        handle_notify(PubSub.AgentMigrationCreated, migration, actor: bot)
        {:ok, settings}

      err ->
        err
    end
  end

  defp migration_attrs(
         attrs,
         %DeploymentSettings{helm_changed: true, agent_helm_values: vals} = settings
       )
       when is_binary(vals) and byte_size(vals) > 0 do
    Map.merge(attrs, %{helm_values: vals})
    |> migration_attrs(%{settings | helm_changed: false})
  end

  defp migration_attrs(
         attrs,
         %DeploymentSettings{version_changed: true, agent_version: vsn} = settings
       ) do
    Map.merge(attrs, %{ref: vsn})
    |> migration_attrs(%{settings | version_changed: false})
  end

  defp migration_attrs(attrs, _),
    do: Map.merge(attrs, %{name: "settings-#{Console.rand_alphanum(10)}"})

  defp do_enable(settings, user) do
    start_transaction()
    |> add_operation(:settings, fn _ ->
      DeploymentSettings.changeset(settings, %{enabled: true})
      |> allow(user, :write)
      |> when_ok(:update)
    end)
    |> add_operation(:install, fn _ ->
      with {:ok, %{plain_deploy_token: token}} <- Clusters.ensure_deploy_token(Clusters.local_cluster()) do
        Services.api_url("gql")
        |> Plural.install_cd(token)
      end
    end)
    |> execute(extract: :settings)
    |> notify(:update, user)
  end

  defp notify({:ok, %DeploymentSettings{} = settings}, :update, user),
    do: handle_notify(PubSub.DeploymentSettingsUpdated, settings, actor: user)

  defp notify(pass, _, _), do: pass

  @doc """
  Need to force this module to recompile whenever the associated text files change
  """
  def __mix_recompile__?() do
    agent = File.read!("AGENT_VERSION") |> String.trim()
    kube = File.read!("KUBE_VERSION") |> String.trim()
    agent != @agent_vsn or kube != @kube_vsn
  end
end
