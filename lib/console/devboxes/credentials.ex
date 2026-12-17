defmodule Console.Devboxes.Credentials do
  @moduledoc """
  Instance-scoped devbox credentials (DBX-12).  Everything is minted per instance and dies with it:

    * ai proxy and console tokens are JWTs of type `devbox` whose subject is the instance, carrying its workbench and
      the `scopes` they reach: `ai_proxy` for ai proxy tokens, `ai_proxy`, `workbench_mcp` and `workbench_files`
      (the instance's own workbench MCP and filesystem, as its owner, `ConsoleWeb.Plugs.DevboxToken`) for console
      tokens.  They only verify while the
      instance is live and its credentials aren't revoked, and are never a console login (`Console.Guardian` rejects
      them): egress injects console tokens on every request to the console host, which anyone with a terminal on the
      instance can make;
    * scm tokens come from the box's scm connections (or the default one), as for agent runs, one per connection
      host, as the complete `Authorization` credential for git and the provider's API (basic `user:token` for
      github, gitlab, bitbucket and azure devops).  They're the only credential also minted for the box itself
      (`devbox_credentials/2`), for the golden boot of its template, which clones the runner's repositories;
    * oidc tokens are workload identity JWTs from the box's issuer (`Console.WorkloadIdentity`), one per cloud
      identity, which cloud accounts exchange directly for their own short-lived credentials;
    * `claude_oauth` and `codex` are the instance owner's linked subscription (`Console.Devboxes.AgentCredentials`),
      for agents billed to it.
  """
  use Console.Services.Base
  import Console.Deployments.Pr.Git, only: [backfill_token_with_expiry: 1]
  alias Console.Deployments.Pr.Git
  alias Console.AI.Tool
  alias Console.Devboxes.{AgentCredentials, Error}
  alias Console.WorkloadIdentity
  alias Console.WorkloadIdentity.Scopes.Devboxes, as: DevboxScope
  alias Console.Schema.{Devbox, DevboxInstance, ScmConnection, Workbench}

  @ttl 60 * 60
  @refresh_ahead 10 * 60
  @cache Console.conf(:cache_adapter)
  @proxy_ttl :timer.minutes(1)
  @typ "devbox"
  @scopes ~w(ai_proxy workbench_mcp workbench_files)

  @type credential :: %{
    optional(:metadata) => map,
    kind: atom,
    token: binary,
    host: binary | nil,
    header_name: binary,
    header_format: binary,
    expires_at: DateTime.t,
    refresh_after: DateTime.t
  }

  @spec ttl() :: integer
  def ttl(), do: @ttl

  @doc """
  The JWT `typ` of devbox tokens.
  """
  @spec token_type() :: binary
  def token_type(), do: @typ

  @doc """
  Mints a box-scoped probe token, used by the operator's catalog probe.
  """
  @spec mint_probe_token(Devbox.t) :: {:ok, binary, DateTime.t} | Console.error
  def mint_probe_token(%Devbox{} = devbox), do: sign(devbox, %{"scopes" => ["probe"]})

  @doc """
  Mints an instance-scoped ai proxy token.
  """
  @spec mint_ai_proxy_token(DevboxInstance.t) :: {:ok, binary, DateTime.t} | Console.error
  def mint_ai_proxy_token(%DevboxInstance{} = inst), do: instance_token(inst, ["ai_proxy"])

  @doc """
  Mints an instance-scoped console token, for the AI proxy, the instance's workbench MCP, and its filesystem.
  """
  @spec console_token(DevboxInstance.t) :: {:ok, binary, DateTime.t} | Console.error
  def console_token(%DevboxInstance{} = inst), do: instance_token(inst, @scopes)

  defp instance_token(%DevboxInstance{workbench_id: wb_id} = inst, scopes),
    do: sign(inst, %{"workbench_id" => wb_id, "scopes" => scopes})

  defp sign(resource, claims) do
    with {:ok, token, %{"exp" => exp}} <- Console.Guardian.encode_and_sign(resource, claims, token_type: @typ, ttl: {@ttl, :second}),
      do: {:ok, token, DateTime.from_unix!(exp)}
  end

  @doc """
  Verifies an instance token for one of its scopes (`ai_proxy`, `workbench_mcp` or `workbench_files`), returning the live instance with
  its owner and workbench preloaded.
  """
  @spec verify(binary, binary) :: {:ok, DevboxInstance.t} | Console.error
  def verify(token, scope) when scope in @scopes do
    with {:ok, inst} <- verified_instance(token, scope, &Repo.get(DevboxInstance, &1)) do
      if live?(inst), do: {:ok, Repo.preload(inst, [:workbench, :user])}, else: {:error, "devbox instance has ended"}
    end
  end

  defp verified_instance(token, scope, fetch) do
    with {:ok, %{"sub" => "devbox_instance:" <> id, "scopes" => scopes} = claims} <-
           Console.Guardian.decode_and_verify(token, %{"typ" => @typ}),
         true <- scope in scopes,
         %DevboxInstance{workbench_id: wb_id} = inst <- fetch.(id),
         true <- claims["workbench_id"] == wb_id,
         :ok <- authorize_origin(inst) do
      {:ok, inst}
    else
      _ -> {:error, "invalid devbox token"}
    end
  end

  # the proxy authenticates every model call, so the instance and its workbench are cached in the partitioned
  # cache; `revoke/1` evicts it cluster-wide, so only budget changes can lag, by up to the ttl
  defp proxy_instance(id) do
    Console.Cache.fetch_or_store(@cache, proxy_key(id), fn ->
      with %DevboxInstance{} = inst <- Repo.get(DevboxInstance, id),
        do: Repo.preload(inst, [:workbench])
    end, ttl: @proxy_ttl, negative_ttl: @proxy_ttl)
  end

  # Older cached structs predate the durable origin. Refill them once after upgrade.
  defp proxy_key(id), do: {:devbox_proxy_auth, 2, id}

  defp authorize_origin(%DevboxInstance{managed_run_id: nil}), do: :ok
  defp authorize_origin(%DevboxInstance{} = inst) do
    with {:ok, _} <- Console.Devboxes.AgentRuns.gateway_binding(inst), do: :ok
  end

  @doc """
  Verifies a token presented to the AI proxy by a devbox instance, returning the instance with the workbench
  preloaded.  Accepts the instance's ai proxy and console tokens: egress injects the console token on the console
  host, which also serves the AI proxy unless it has a host of its own.  Fails when the instance has ended or its
  workbench budget is exhausted.
  """
  @spec verify_ai_proxy(binary) :: {:ok, DevboxInstance.t} | Console.error
  def verify_ai_proxy(token) when is_binary(token) do
    with {:ok, inst} <- verified_instance(token, "ai_proxy", &proxy_instance/1),
      do: verify_instance(inst)
  end
  def verify_ai_proxy(_), do: {:error, "invalid devbox token"}

  @doc """
  Whether a bearer token claims to be a devbox token.  Unverified: only for routing a request to `verify/2`.
  """
  @spec devbox_token?(binary) :: boolean
  def devbox_token?(token) when is_binary(token) do
    case Guardian.peek(Console.Guardian, token) do
      %{claims: %{"typ" => @typ}} -> true
      _ -> false
    end
  rescue
    _ -> false
  end
  def devbox_token?(_), do: false

  defp verify_instance(%DevboxInstance{workbench: wb} = inst) do
    with {:live, true} <- {:live, live?(inst)},
         {:budget, true} <- {:budget, budget_available?(wb)} do
      {:ok, inst}
    else
      {:live, _} -> {:error, "devbox instance has ended"}
      {:budget, _} -> {:error, "workbench budget is exhausted"}
    end
  end

  @doc """
  Whether the workbench has budget left for AI proxy traffic.
  """
  @spec budget_available?(Workbench.t | nil) :: boolean
  def budget_available?(%Workbench{budget: %Workbench.Budget{} = budget}), do: Workbench.Budget.available?(budget)
  def budget_available?(_), do: true

  @doc """
  Revokes every credential minted for an instance: its tokens stop verifying once `credentials_revoked_at` is set.
  Idempotent.
  """
  @spec revoke(DevboxInstance.t) :: {:ok, DevboxInstance.t} | Console.error
  def revoke(%DevboxInstance{credentials_revoked_at: %DateTime{}} = inst), do: {:ok, inst}
  def revoke(%DevboxInstance{id: id} = inst) do
    inst
    |> DevboxInstance.changeset(%{credentials_revoked_at: DateTime.utc_now()})
    |> Repo.update()
    |> when_ok(fn revoked ->
      @cache.delete(proxy_key(id))
      revoked
    end)
  end

  @doc """
  Mints the credentials the gateway's credential provider asked for (`Ingest.GetInstanceCredentials`).  Selectors
  are maps with a `kind` (`:scm`, `:ai_proxy`, `:console`, `:oidc`, `:claude_oauth`, `:codex` or `:gemini_api_key`) and, for scm, an
  optional `host`, for oidc an optional cloud `identity` name.
  """
  @spec instance_credentials(DevboxInstance.t, [map]) :: {:ok, [credential]} | Console.error
  def instance_credentials(%DevboxInstance{} = inst, selectors) do
    with true <- live?(inst) || {:error, "devbox instance has ended, its credentials are revoked"},
         {:ok, _} <- Console.Devboxes.AgentRuns.gateway_binding(inst) do
      Enum.reduce_while(selectors, {:ok, []}, fn selector, {:ok, acc} ->
        case credentials(inst, selector) do
          {:ok, creds} -> {:cont, {:ok, acc ++ creds}}
          err -> {:halt, err}
        end
      end)
    end
  end

  @doc """
  Mints the scm credentials of a box's golden boot (`Ingest.GetInstanceCredentials` with a `devbox_id`), which
  clones the runner's repositories before any instance exists.  Every other kind is instance-scoped.
  """
  @spec devbox_credentials(Devbox.t, [map]) :: {:ok, [credential]} | Console.error
  def devbox_credentials(%Devbox{} = devbox, selectors) do
    Enum.reduce_while(selectors, {:ok, []}, fn
      %{kind: :scm} = selector, {:ok, acc} ->
        case scm_credentials(devbox, selector) do
          {:ok, creds} -> {:cont, {:ok, acc ++ creds}}
          err -> {:halt, err}
        end
      %{kind: kind}, _ ->
        {:halt, Error.unsupported("only scm credentials are minted for a devbox's golden boot, not #{kind}")}
    end)
  end

  defp credentials(inst, %{kind: :ai_proxy}) do
    with {:ok, token, exp} <- mint_ai_proxy_token(inst),
      do: {:ok, [credential(:ai_proxy, token, exp)]}
  end

  defp credentials(inst, %{kind: :console}) do
    with {:ok, token, exp} <- console_token(inst),
      do: {:ok, [credential(:console, token, exp)]}
  end

  defp credentials(inst, %{kind: :scm} = selector), do: scm_credentials(inst, selector)

  defp credentials(inst, %{kind: :oidc} = selector) do
    %{devbox: devbox} = inst = Repo.preload(inst, [:devbox, :workbench, :user])
    case cloud_identities(devbox, selector[:identity]) do
      [] -> {:error, "devbox #{devbox.name} has no cloud identity #{selector[:identity] || ""}" |> String.trim()}
      ids ->
        Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, acc} ->
          case oidc_credential(inst, id) do
            {:ok, cred} -> {:cont, {:ok, acc ++ [cred]}}
            err -> {:halt, err}
          end
        end)
    end
  end

  defp credentials(inst, %{kind: kind}) when kind in ~w(claude_oauth codex gemini_api_key)a,
    do: AgentCredentials.deliver(inst, kind)

  defp credentials(_, %{kind: kind}), do: Error.unsupported("#{kind} credentials are not supported for devboxes yet")

  defp scm_credentials(resource, selector) do
    resource
    |> scm_connections(selector[:host])
    |> Enum.reduce_while({:ok, []}, fn conn, {:ok, acc} ->
      case backfill_token_with_expiry(conn) do
        {:ok, %ScmConnection{token: token} = conn, exp} when is_binary(token) ->
          {:cont, {:ok, acc ++ [scm_credential(conn, exp || expiry())]}}
        {:ok, _, _} -> {:cont, {:ok, acc}}
        err -> {:halt, err}
      end
    end)
  end

  defp cloud_identities(%Devbox{cloud_identities: ids}, name) when name in [nil, ""], do: ids || []
  defp cloud_identities(%Devbox{cloud_identities: ids}, name), do: Enum.filter(ids || [], & &1.name == name)

  defp oidc_credential(%DevboxInstance{devbox: devbox} = inst, identity) do
    aud = DevboxScope.audience(identity)
    ttl = oidc_ttl(identity)
    with {:ok, token, claims} <- WorkloadIdentity.mint({DevboxScope.type(), devbox.id}, %{
                                   subject: DevboxScope.subject(devbox),
                                   audience: aud,
                                   ttl: ttl,
                                   claims: oidc_claims(inst)
                                 }) do
      exp = DateTime.from_unix!(claims["exp"])
      {:ok, %{
        kind: :oidc,
        identity: identity.name,
        token: token,
        expires_at: exp,
        refresh_after: DateTime.add(exp, -min(@refresh_ahead, div(ttl, 5)), :second),
        metadata: identity_metadata(identity, aud, WorkloadIdentity.issuer_url(DevboxScope.type(), devbox.id))
      }}
    end
  end

  defp oidc_ttl(%Devbox.CloudIdentity{duration_seconds: secs}) when is_integer(secs) and secs > 0,
    do: min(secs, DevboxScope.max_ttl())
  defp oidc_ttl(_), do: DevboxScope.default_ttl()

  defp oidc_claims(%DevboxInstance{} = inst) do
    tags = %{
      "devbox" => [inst.devbox.name],
      "instance" => [inst.id],
      "workbench" => [inst.workbench && inst.workbench.name],
      "user" => [inst.user && inst.user.email]
    }
    |> Enum.reject(fn {_, [v]} -> is_nil(v) end)
    |> Map.new()

    %{
      "instance" => inst.id,
      "workbench" => inst.workbench && inst.workbench.name,
      "user" => inst.user && inst.user.email,
      "repositories" => inst.repositories || [],
      "https://aws.amazon.com/tags" => %{"principal_tags" => tags, "transitive_tag_keys" => Map.keys(tags)}
    }
    |> Console.drop_nils()
  end

  defp identity_metadata(identity, aud, issuer) do
    identity
    |> Map.from_struct()
    |> Map.take(~w(provider role_arn duration_seconds workload_identity_provider service_account tenant_id client_id authority_host)a)
    |> Console.drop_nils()
    |> Map.new(fn {k, v} -> {to_string(k), (is_atom(v) && to_string(v)) || v} end)
    |> Map.merge(%{"audience" => aud, "issuer" => issuer})
  end

  defp credential(kind, token, expires_at) do
    %{
      kind: kind,
      token: token,
      host: nil,
      header_name: "Authorization",
      header_format: header_format(kind),
      expires_at: expires_at,
      refresh_after: DateTime.add(expires_at, -@refresh_ahead, :second)
    }
  end

  defp header_format(_), do: "Bearer %s"

  # egress writes Sprintf(header_format, token) on the SCM host and all its companions (api.github.com, ...), so one
  # value has to serve git smart-HTTP and the REST API: basic auth where the provider's git endpoint requires it,
  # with the user:token pair as the token. Egress caches it until expires_at, so app installation tokens carry
  # github's expiry
  defp scm_credential(%ScmConnection{token: token} = conn, expires_at) do
    cred = %{credential(:scm, token, expires_at) | host: scm_host(conn)}
    case basic_user(conn) do
      user when is_binary(user) ->
        %{cred | token: Base.encode64("#{user}:#{token}"), header_format: "Basic %s"}
        |> Map.put(:metadata, %{"scheme" => "basic", "username" => user})
      nil -> Map.put(cred, :metadata, %{"scheme" => "bearer"})
    end
    |> update_in([:metadata], &Map.put(&1, "https_origin", scm_origin(conn)))
  end

  defp basic_user(%ScmConnection{type: :github}), do: "x-access-token"
  defp basic_user(%ScmConnection{type: :gitlab}), do: "oauth2"
  defp basic_user(%ScmConnection{type: :bitbucket, username: u}) when is_binary(u) and byte_size(u) > 0, do: u
  defp basic_user(%ScmConnection{type: :bitbucket}), do: "x-token-auth"
  defp basic_user(%ScmConnection{type: :bitbucket_datacenter, username: u}) when is_binary(u) and byte_size(u) > 0, do: u
  defp basic_user(%ScmConnection{type: :bitbucket_datacenter, bitbucket_datacenter: %{user_slug: u}}) when is_binary(u), do: u
  defp basic_user(%ScmConnection{type: :azure_devops, azure: %{username: u}}) when is_binary(u), do: u
  defp basic_user(%ScmConnection{type: :azure_devops}), do: ""
  defp basic_user(_), do: nil

  @doc """
  The scm connections usable from an instance: the box's own, or the default connection.
  """
  @spec scm_connections(DevboxInstance.t | Devbox.t, binary | nil) :: [ScmConnection.t]
  def scm_connections(%DevboxInstance{} = inst, host) do
    %{devbox: devbox} = Repo.preload(inst, [devbox: :scm_connections])
    scm_connections(devbox, host)
  end

  def scm_connections(%Devbox{} = devbox, host) do
    case Repo.preload(devbox, [:scm_connections]) do
      %Devbox{scm_connections: [_ | _] = conns} -> conns
      _ -> Enum.filter([Tool.scm_connection()], & &1)
    end
    |> Enum.filter(&matches_selector?(&1, host))
  end

  # A fully qualified selector is used by managed git. Bare host selectors are
  # retained for the existing egress credential provider and golden boots.
  defp matches_selector?(_, host) when host in [nil, ""], do: true
  defp matches_selector?(conn, "https://" <> _ = origin), do: scm_origin(conn) == origin
  defp matches_selector?(conn, host), do: scm_host(conn) == normalize_host(host)

  defp normalize_host(host), do: host |> String.trim() |> String.downcase() |> String.trim_trailing(".")

  @doc "The SCM connection whose HTTPS origin serves this git repository."
  @spec scm_connection(DevboxInstance.t | Devbox.t, binary) :: ScmConnection.t | nil
  def scm_connection(resource, repository) do
    with %URI{} = uri <- Git.repository_uri(repository),
         authority when is_binary(authority) <- Git.https_authority(uri),
      do: List.first(scm_connections(resource, "https://" <> authority))
  end

  @doc "The hostname of a repository in HTTPS or SSH form."
  def repository_host(url) do
    case Git.repository_uri(url) do
      %URI{host: host} -> normalize_host(host)
      _ -> nil
    end
  end

  defp scm_origin(conn) do
    with authority when is_binary(authority) <- Git.scm_authority(conn), do: "https://" <> authority
  end

  defp scm_host(%ScmConnection{base_url: url}) when is_binary(url) and byte_size(url) > 0 do
    case URI.new(url) do
      {:ok, %URI{host: host}} when is_binary(host) -> normalize_host(host)
      _ -> nil
    end
  end
  defp scm_host(conn) do
    case scm_origin(conn) do
      "https://" <> _ = origin -> URI.parse(origin).host
      _ -> nil
    end
  end

  defp live?(%DevboxInstance{status: status, credentials_revoked_at: nil}), do: !DevboxInstance.terminal?(status)
  defp live?(_), do: false

  defp expiry(), do: DateTime.add(DateTime.utc_now(), @ttl, :second)
end
