defmodule Console.Federation do
  @moduledoc """
  Federated identity for the deployment operator, replacing the static cluster deploy token as the operator's way in.

  The operator publishes its cluster's service account signing keys (a JWKS).  From then on the operator, and every
  workload it runs, proves who it is with a projected service account token that is verified against those keys,
  see `Console.Federation.Workload` for the per-workload half.  The console can't reach into clusters (egress only
  networking), so the upload itself is the root of trust, and is protected as follows:

    * `bootstrap/2` is authenticated by the deploy token.  It is only accepted while the cluster has no live
      lease, ie on first boot and to recover after the operator has been away for longer than the lease.  A recovery
      can be set to wait for admin approval (`recovery: :approve`).
    * every other change is a signed publish carried by `exchange/3`, which needs two factors: the operator's own key
      signs the publish, and a service account token must verify against the keys already trusted, so reading the
      operator's secret isn't enough to take a cluster over.
    * publishes replace the whole key set, with a compare and swap on `generation`, so retries are idempotent.  Keys
      that drop out of a publish keep verifying until every token they signed has expired.
    * the operator's key rotates in two phases: the new key is proposed signed by the old one, which keeps verifying
      for a grace period, so a crash at any point converges.

  While a cluster is federated its deploy token is narrowed to what is needed for the tunnel and recovery, see `narrow/1`.
  """
  use Console.Services.Base
  import Console.Deployments.Policies, only: [allow: 3]
  alias Console.Federation.{Keys, Workload, Identity, Workloads}
  alias Console.Schema.{Cluster, ClusterFederation, User}
  alias Console.Schema.AccessToken.Scope

  @audience "plural-federation"
  @lease_ttl 24 * 60 * 60
  # old keys have to outlive every token they could have signed, ie the max token lifetime plus skew
  @retire_grace Keys.max_token_ttl() + 5 * 60
  # the operator's previous key keeps verifying for a little longer than the lease
  @operator_key_grace 48 * 60 * 60
  @publish_window 10 * 60
  @cache Console.conf(:local_cache)
  @narrowed_scopes ["cluster.self", "federation.bootstrap"]

  @type error :: {:error, binary} | {:error, atom, binary}

  def audience(), do: @audience

  @spec get(binary) :: ClusterFederation.t | nil
  def get(cluster_id), do: Repo.one(ClusterFederation.for_cluster(cluster_id))

  @doc """
  Whether a cluster is federated, cached briefly since it's checked on every deploy token request
  """
  @spec federated?(binary) :: boolean
  def federated?(cluster_id) do
    !!Console.Cache.fetch_or_store(@cache, {:federated, cluster_id}, fn ->
      case get(cluster_id) do
        %ClusterFederation{} -> true
        _ -> nil
      end
    end, ttl: :timer.seconds(30), negative_ttl: :timer.seconds(30))
  end

  @doc """
  Resolves a cluster credential to the cluster principal it authenticates: a deploy token (narrowed once the cluster has
  federated) or a workload token.  Nil if it isn't a valid credential.
  """
  @spec authenticate(binary) :: Cluster.t | nil
  def authenticate("deploy-" <> _ = token) do
    with %Cluster{} = cluster <- Console.Deployments.Clusters.get_by_deploy_token(token),
      do: narrow(cluster)
  end
  def authenticate(token) when is_binary(token) do
    case Workload.principal(token) do
      {:ok, %Cluster{} = cluster} -> cluster
      _ -> nil
    end
  end
  def authenticate(_), do: nil

  @doc """
  Narrows a cluster authenticated by its deploy token to the tunnel and recovery scopes once it has federated, so a
  leaked deploy token is no longer a way into the cluster's API.

  Operators roll out progressively, and until one has fully moved over its deploy token has to keep working exactly as
  it always has.  So a deploy token is narrowed only once all of these hold:

    * the operator has *activated*: it exchanged its service account token for an API token and reported its workloads
      (`activated_at`).  Registering its keys isn't enough, that only proves it can upload a JWKS, not that it
      authenticates with the federated token.  A cluster still on an old operator never registers at all
    * `narrow_grace/0` has passed since it activated, so runs an old operator started, whose pods carry the deploy token,
      can finish
    * it is still renewing its lease, so an operator rolled back to a build that can't federate gets its deploy token back
      once the lease lapses, as it could then re-register anyway

  Anything short of that leaves the deploy token as it is.
  """
  @spec narrow(Cluster.t) :: Cluster.t
  def narrow(%Cluster{id: id} = cluster) do
    case narrowed?(id) do
      true -> %{cluster | scopes: [%Scope{apis: @narrowed_scopes}]}
      false -> cluster
    end
  end

  @doc "How long after a cluster first federates its deploy token keeps working in full, in seconds"
  @spec narrow_grace() :: integer
  def narrow_grace(), do: Console.conf(:federation_narrow_grace, 24 * 60 * 60)

  @doc "Whether a cluster's deploy token is narrowed, cached briefly since it's checked on every deploy token request"
  @spec narrowed?(binary) :: boolean
  def narrowed?(cluster_id) do
    Console.Cache.fetch_or_store(@cache, {:narrowed, cluster_id}, fn ->
      case get(cluster_id) do
        %ClusterFederation{} = fed -> {narrowing?(fed, DateTime.utc_now())}
        _ -> {false}
      end
    end, ttl: :timer.seconds(30))
    |> elem(0)
  end

  defp narrowing?(%ClusterFederation{activated_at: %DateTime{} = at} = fed, now) do
    ClusterFederation.lease_live?(fed, now) and DateTime.diff(now, at, :second) >= narrow_grace()
  end
  defp narrowing?(_, _), do: false

  @doc """
  Registers (or, once the lease has lapsed, recovers) a cluster's federation.  Authenticated by the deploy token.

  Expects the cluster's `jwks`, a service account token (`sa_token`) minted for the `plural-federation` audience by
  the operator's service account, the operator's ES256 public `operator_key` and the operator's `namespace`.
  """
  @spec bootstrap(Cluster.t, map) :: {:ok, map} | error
  def bootstrap(%Cluster{id: cluster_id}, %{} = attrs) do
    now = DateTime.utc_now()
    Repo.transaction(fn ->
      existing = lock(cluster_id)
      with {:ok, proposal} <- proposal(attrs, existing),
           {:ok, result} <- bootstrap_or_resume(cluster_id, existing, proposal, now) do
        result
      else
        {:error, _} = err -> Repo.rollback(err)
        {:error, _, _} = err -> Repo.rollback(err)
      end
    end)
    |> unwrap()
  end

  # While the lease is live a registration is only answered for the operator the console already trusts, which is handed
  # the lease it holds rather than a new one.  That's how an operator recovers a lease whose response it lost, or picks up
  # a recovery an admin approved.  Anyone else waits for the lease to lapse.
  defp bootstrap_or_resume(cluster_id, existing, proposal, now) do
    case existing && ClusterFederation.lease_live?(existing, now) do
      true -> resume(existing, proposal)
      _ -> apply_bootstrap(cluster_id, existing, proposal, now)
    end
  end

  defp resume(%ClusterFederation{} = fed, proposal) do
    case same_identity?(fed, proposal) do
      true -> {:ok, view(fed)}
      false -> {:error, :lease_live, "this cluster's federation lease is still live"}
    end
  end

  # the token was verified against the keys it came with, which have to be keys the console already trusts, from the
  # operator's service account, carrying the operator's own key
  defp same_identity?(%ClusterFederation{} = fed, proposal) do
    signer = Enum.find(proposal.keys, &(&1["kid"] == proposal.signing_kid))

    fed.operator_sub == proposal.sub and fed.operator_keys["current"] == proposal.operator_key and
      not is_nil(signer) and signer in Keys.verifying_keys(fed)
  end

  defp proposal(%{"jwks" => jwks, "sa_token" => token, "operator_key" => op_key, "namespace" => ns}, existing)
      when is_binary(token) and is_binary(ns) do
    with {:ok, keys} <- Keys.sanitize(jwks),
         {:ok, op_key} <- operator_key(op_key),
         {:ok, claims} <- Keys.verify(token, keys, @audience),
         {:ok, %{namespace: ^ns, service_account: sa}} <- bound(claims, ns),
         :ok <- same_operator(existing, "system:serviceaccount:#{ns}:#{sa}") do
      {:ok, %{
        keys: keys,
        operator_key: op_key,
        namespace: ns,
        sub: "system:serviceaccount:#{ns}:#{sa}",
        issuer: claims["iss"],
        signing_kid: signing_kid(token)
      }}
    end
  end
  defp proposal(_, _), do: {:error, "jwks, sa_token, operator_key and namespace are required"}

  defp signing_kid(token) do
    case Jason.decode(JOSE.JWS.peek_protected(token)) do
      {:ok, %{"kid" => kid}} -> kid
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp bound(claims, ns) do
    case Keys.bound_identity(claims) do
      {:ok, %{namespace: ^ns}} = res -> res
      {:ok, _} -> {:error, "service account token is not from the operator's namespace"}
      err -> err
    end
  end

  # changing which service account is the operator takes an admin un-federating the cluster first
  defp same_operator(nil, _), do: :ok
  defp same_operator(%ClusterFederation{operator_sub: sub}, sub), do: :ok
  defp same_operator(_, _), do: {:error, "the operator's service account can't change without un-federating the cluster"}

  defp apply_bootstrap(cluster_id, %ClusterFederation{recovery: :approve} = fed, proposal, _now) do
    fed
    |> ClusterFederation.changeset(%{pending: pending(proposal)})
    |> Repo.update()
    |> case do
      {:ok, _} -> {:ok, %{status: "pending_approval", cluster_id: cluster_id}}
      {:error, cs} -> {:error, "failed to record recovery: #{inspect(cs.errors)}"}
    end
  end
  defp apply_bootstrap(cluster_id, existing, proposal, now), do: persist(cluster_id, existing, proposal, now)

  defp persist(cluster_id, existing, proposal, now) do
    attrs = %{
      cluster_id: cluster_id,
      operator_namespace: proposal.namespace,
      operator_sub: proposal.sub,
      issuer: proposal.issuer,
      digest: Keys.digest(proposal.keys),
      trusted_keys: wrap_keys(proposal.keys),
      operator_keys: %{"current" => proposal.operator_key, "previous" => nil, "previous_until" => nil},
      generation: next_generation(existing),
      pending: nil,
      # a re-registered operator proves itself again before its deploy token narrows
      activated_at: nil
    }
    |> Map.merge(lease(now))

    (existing || %ClusterFederation{})
    |> ClusterFederation.changeset(attrs)
    |> Repo.insert_or_update()
    |> case do
      {:ok, fed} -> evict(cluster_id) && {:ok, view(fed)}
      {:error, cs} -> {:error, "failed to save federation: #{inspect(cs.errors)}"}
    end
  end

  defp pending(proposal) do
    %{
      "keys" => proposal.keys,
      "operator_key" => proposal.operator_key,
      "namespace" => proposal.namespace,
      "sub" => proposal.sub,
      "issuer" => proposal.issuer
    }
  end

  defp next_generation(%ClusterFederation{generation: g}), do: g + 1
  defp next_generation(_), do: 1

  @doc """
  Applies a recovery which was held for approval.
  """
  @spec approve(binary, User.t) :: {:ok, map} | error
  def approve(cluster_id, %User{} = user) do
    now = DateTime.utc_now()
    Repo.transaction(fn ->
      with %ClusterFederation{pending: %{} = pending} = fed <- lock(cluster_id) || {:error, "cluster is not federated"},
           {:ok, _} <- allow(Repo.get!(Cluster, cluster_id), user, :write),
           proposal = %{
             keys: pending["keys"],
             operator_key: pending["operator_key"],
             namespace: pending["namespace"],
             sub: pending["sub"],
             issuer: pending["issuer"]
           },
           {:ok, result} <- persist(cluster_id, fed, proposal, now) do
        result
      else
        %ClusterFederation{} -> Repo.rollback({:error, "there is no recovery awaiting approval"})
        {:error, _} = err -> Repo.rollback(err)
        {:error, _, _} = err -> Repo.rollback(err)
      end
    end)
    |> unwrap()
  end

  @doc """
  Sets whether a recovery (the deploy token replacing a federation whose lease has lapsed) is applied as it arrives, or
  waits for an admin to approve it.
  """
  @spec set_recovery(binary, ClusterFederation.Recovery.t, User.t) :: {:ok, ClusterFederation.t} | error
  def set_recovery(cluster_id, recovery, %User{} = user) when recovery in [:auto, :approve] do
    with {:ok, _} <- allow(Repo.get!(Cluster, cluster_id), user, :write),
         %ClusterFederation{} = fed <- get(cluster_id) || {:error, "cluster is not federated"} do
      fed
      |> ClusterFederation.changeset(%{recovery: recovery})
      |> Repo.update()
    end
  end

  @doc """
  Removes a cluster's federation, restoring its full deploy token.  The recovery path for a lost operator and the way to
  roll an operator back to a build that doesn't federate.
  """
  @spec unfederate(binary, User.t) :: {:ok, ClusterFederation.t | nil} | error
  def unfederate(cluster_id, %User{} = user) do
    with {:ok, _} <- allow(Repo.get!(Cluster, cluster_id), user, :write) do
      case get(cluster_id) do
        %ClusterFederation{} = fed ->
          with {:ok, fed} <- Repo.delete(fed) do
            evict(cluster_id)
            {:ok, fed}
          end
        nil -> {:ok, nil}
      end
    end
  end

  @doc """
  The operator's token exchange.  Authenticated by the operator's service account token (`sa_token`), and a `lease_id`
  in `attrs`, and optionally carrying a signed `publish` payload (a compact jws), which is how keys rotate.

  Returns an unrestricted cluster token for the operator, a renewed lease, and the current `generation` and `digest`.
  If the operator sent its local jwks `digest` and it differs from the stored one `publish_required` is set.
  """
  @spec exchange(binary, binary, map) :: {:ok, map} | error
  def exchange(cluster_id, sa_token, %{} = attrs) when is_binary(cluster_id) and is_binary(sa_token) do
    now = DateTime.utc_now()
    Repo.transaction(fn ->
      with %ClusterFederation{} = fed <- lock(cluster_id) || {:error, :not_federated, "cluster is not federated"},
           {:ok, _} <- authenticate_operator(fed, sa_token, now),
           :ok <- check_lease(fed, attrs["lease_id"]),
           {:ok, workloads} <- Workloads.sanitize(attrs["workloads"]),
           {:ok, fed} <- maybe_publish(fed, attrs["publish"], now),
           {:ok, fed} <- renew(fed, workloads, now),
           %Cluster{} = cluster <- Repo.get(Cluster, cluster_id) || {:error, "cluster not found"},
           {:ok, token, exp} <- Workload.mint(cluster, "operator", cluster_id, nil, nil) do
        view(fed)
        |> Map.merge(%{
          access_token: token,
          expires_at: exp,
          publish_required: stale?(fed, attrs["digest"])
        })
      else
        {:error, _} = err -> Repo.rollback(err)
        {:error, _, _} = err -> Repo.rollback(err)
      end
    end)
    |> unwrap()
  end
  def exchange(_, _, _), do: {:error, "cluster_id and a service account token are required"}

  @doc """
  Exchanges a workload's projected service account token for a scoped workload token.  `kind` and `id` name the
  workload (see `Console.Federation.Identity`), and the token must have been minted for that kind's audience by exactly
  the service account and pod the console expects of it, on the cluster that run belongs to.  The caller never asks for
  scopes, they come from the kind.
  """
  @spec exchange_workload(binary, binary, binary) :: {:ok, map} | error
  def exchange_workload(kind, id, sa_token) when is_binary(kind) and is_binary(sa_token) do
    now = DateTime.utc_now()
    with {:ok, exp} <- expected(kind, id),
         %ClusterFederation{} = fed <- get(exp.cluster_id) || {:error, :not_federated, "cluster is not federated"},
         {:ok, claims} <- unauthorized(Keys.verify(sa_token, Keys.verifying_keys(fed, now), Identity.audience(kind), now)),
         {:ok, ident} <- unauthorized(Keys.bound_identity(claims)),
         :ok <- expected_identity(exp, fed, ident),
         %Cluster{} = cluster <- Repo.get(Cluster, exp.cluster_id) || {:error, :forbidden, "cluster not found"},
         {:ok, token, expires_at} <- Workload.mint(cluster, kind, exp.id, exp.scopes, exp.ids) do
      {:ok, %{access_token: token, expires_at: expires_at}}
    end
  end
  def exchange_workload(_, _, _), do: {:error, "a service account token is required"}

  # not found and not live look the same from outside, an unauthenticated caller learns nothing about runs
  defp expected(kind, id) do
    case Identity.resolve(kind, id) do
      {:ok, exp} -> {:ok, exp}
      {:error, msg} -> {:error, :forbidden, msg}
    end
  end

  defp expected_identity(exp, fed, ident) do
    case Identity.matches?(exp, fed, ident) do
      true -> :ok
      false -> {:error, :unauthorized, "service account token is not the expected identity for this #{exp.kind}"}
    end
  end

  defp unauthorized({:ok, _} = ok), do: ok
  defp unauthorized({:error, reason}), do: {:error, :unauthorized, reason}

  defp stale?(_, nil), do: false
  defp stale?(%ClusterFederation{digest: digest}, theirs) when is_binary(theirs), do: digest != theirs
  defp stale?(_, _), do: false

  defp authenticate_operator(%ClusterFederation{operator_sub: sub} = fed, token, now) do
    with {:ok, claims} <- Keys.verify(token, Keys.verifying_keys(fed, now), @audience, now),
         {:ok, _} <- Keys.bound_identity(claims),
         ^sub <- claims["sub"] do
      {:ok, claims}
    else
      {:error, reason} -> {:error, :unauthorized, reason}
      _ -> {:error, :unauthorized, "service account token is not the operator's"}
    end
  end

  # the lease id is stable until a recovery replaces the federation, so a mismatch means the operator's view is stale
  # (someone else recovered the cluster)
  defp check_lease(%ClusterFederation{lease_id: id}, id) when is_binary(id), do: :ok
  defp check_lease(_, _), do: {:error, :lease_invalid, "lease is not the cluster's current lease, re-bootstrap the operator"}

  # the operator reports its workloads' identities with every exchange, an older one which doesn't leaves them as they are
  defp renew(fed, workloads, now) do
    attrs = lease(now) |> Map.delete(:lease_id)
    attrs = if is_map(workloads), do: Map.put(attrs, :workloads, Map.merge(fed.workloads || %{}, workloads)), else: attrs
    attrs = activate(attrs, fed, workloads, now)

    fed
    |> ClusterFederation.changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, fed} -> {:ok, fed}
      {:error, _} -> {:error, "failed to renew lease"}
    end
  end

  # the first exchange which reports workloads is the operator starting to use the full federated experience
  defp activate(attrs, %ClusterFederation{activated_at: nil}, %{} = workloads, now) when map_size(workloads) > 0,
    do: Map.put(attrs, :activated_at, now)
  defp activate(attrs, _, _, _), do: attrs

  defp lease(now) do
    %{
      lease_id: Ecto.UUID.generate(),
      lease_expires_at: DateTime.add(now, @lease_ttl, :second)
    }
  end

  defp maybe_publish(fed, nil, _), do: {:ok, fed}
  defp maybe_publish(fed, jws, now) when is_binary(jws) do
    with {:ok, payload, signer} <- verify_publish(fed, jws, now),
         :ok <- check_payload(fed, payload, now),
         {:ok, keys} <- publish_keys(fed, payload),
         {:ok, next_op} <- next_operator_key(payload) do
      apply_publish(fed, payload, signer, keys, next_op, now)
    end
  end
  defp maybe_publish(_, _, _), do: {:error, "publish must be a signed payload"}

  defp verify_publish(%ClusterFederation{operator_keys: ops}, jws, now) do
    candidates =
      [{:current, ops["current"]}, {:previous, previous_key(ops, now)}]
      |> Enum.reject(fn {_, k} -> is_nil(k) end)

    Enum.find_value(candidates, {:error, :unauthorized, "publish signature is invalid"}, fn {which, jwk} ->
      case verify_jws(jwk, jws) do
        {:ok, payload} -> {:ok, payload, which}
        _ -> nil
      end
    end)
  end

  defp previous_key(%{"previous" => %{} = prev, "previous_until" => until}, now) when is_binary(until) do
    case DateTime.from_iso8601(until) do
      {:ok, dt, _} -> DateTime.compare(dt, now) == :gt && prev || nil
      _ -> nil
    end
  end
  defp previous_key(_, _), do: nil

  defp verify_jws(jwk, jws) do
    case JOSE.JWT.verify_strict(JOSE.JWK.from_map(jwk), ["ES256"], jws) do
      {true, %JOSE.JWT{fields: payload}, _} -> {:ok, payload}
      _ -> :error
    end
  rescue
    _ -> :error
  end

  defp check_payload(%ClusterFederation{cluster_id: cid}, %{"cluster_id" => cid, "iat" => iat}, now) when is_integer(iat) do
    case abs(DateTime.to_unix(now) - iat) <= @publish_window do
      true -> :ok
      false -> {:error, :stale_publish, "publish is too old, sign a fresh one"}
    end
  end
  defp check_payload(_, _, _), do: {:error, "publish must name this cluster and carry an iat"}

  defp publish_keys(_, %{"jwks" => %{} = jwks}), do: Keys.sanitize(jwks)
  defp publish_keys(_, _), do: {:ok, nil}

  defp next_operator_key(%{"next_operator_key" => key}), do: operator_key(key)
  defp next_operator_key(_), do: {:ok, nil}

  # a replay of something already applied is a success, which makes a retry after a lost response safe
  defp apply_publish(fed, payload, signer, keys, next_op, now) do
    case {replay?(fed, signer, keys, next_op), signer} do
      {true, _} -> {:ok, fed}
      {false, :previous} -> {:error, :key_superseded, "operator key was rotated, sign with the new key"}
      {false, :current} -> cas_publish(fed, payload, keys, next_op, now)
    end
  end

  defp replay?(fed, :previous, keys, next_op),
    do: next_op != nil and next_op == fed.operator_keys["current"] and same_keys?(fed, keys)
  defp replay?(fed, :current, keys, next_op),
    do: next_op in [nil, fed.operator_keys["current"]] and same_keys?(fed, keys)

  defp same_keys?(_, nil), do: true
  defp same_keys?(%ClusterFederation{} = fed, keys), do: current_kids(fed) == Enum.sort(Enum.map(keys, & &1["kid"]))

  defp current_kids(%ClusterFederation{trusted_keys: tk}),
    do: tk |> Enum.filter(& &1["state"] == "current") |> Enum.map(& &1["jwk"]["kid"]) |> Enum.sort()

  defp cas_publish(%ClusterFederation{generation: gen} = fed, %{"generation" => gen}, keys, next_op, now),
    do: write_publish(fed, keys, next_op, now)
  defp cas_publish(_, _, _, _, _), do: {:error, :generation_conflict, "publish is based on a stale generation"}

  defp write_publish(fed, keys, next_op, now) do
    attrs =
      %{generation: fed.generation + 1}
      |> put_keys(fed, keys, now)
      |> put_operator_key(fed, next_op, now)

    fed
    |> ClusterFederation.changeset(attrs)
    |> Repo.update()
    |> case do
      {:ok, fed} -> {:ok, fed}
      {:error, cs} -> {:error, "failed to apply publish: #{inspect(cs.errors)}"}
    end
  end

  defp put_keys(attrs, _, nil, _), do: attrs
  defp put_keys(attrs, %ClusterFederation{trusted_keys: existing}, keys, now) do
    kids = MapSet.new(keys, & &1["kid"])
    retire_at = DateTime.add(now, @retire_grace, :second)

    carried =
      existing
      |> Enum.reject(& &1["jwk"]["kid"] in kids)
      |> Enum.map(&retire(&1, retire_at, now))
      |> Enum.reject(&is_nil/1)

    Map.merge(attrs, %{trusted_keys: wrap_keys(keys) ++ carried, digest: Keys.digest(keys)})
  end

  # a key that leaves the set keeps verifying until the tokens it signed are gone, and never longer
  defp retire(%{"state" => "current"} = key, retire_at, _), do: Map.merge(key, %{"state" => "retiring", "retire_at" => DateTime.to_iso8601(retire_at)})
  defp retire(%{"state" => "retiring", "retire_at" => at} = key, _, now) do
    case DateTime.from_iso8601(at) do
      {:ok, dt, _} -> DateTime.compare(dt, now) == :gt && key || nil
      _ -> nil
    end
  end
  defp retire(_, _, _), do: nil

  defp put_operator_key(attrs, _, nil, _), do: attrs
  defp put_operator_key(attrs, %ClusterFederation{operator_keys: ops}, next_op, now) do
    case ops["current"] == next_op do
      true -> attrs
      false ->
        Map.put(attrs, :operator_keys, %{
          "current" => next_op,
          "previous" => ops["current"],
          "previous_until" => DateTime.to_iso8601(DateTime.add(now, @operator_key_grace, :second))
        })
    end
  end

  defp wrap_keys(keys), do: Enum.map(keys, & %{"jwk" => &1, "state" => "current", "retire_at" => nil, "kid" => &1["kid"]})

  defp operator_key(%{"kty" => "EC", "crv" => "P-256", "x" => x, "y" => y} = key) when is_binary(x) and is_binary(y) do
    case Map.has_key?(key, "d") do
      true -> {:error, "operator_key must be a public key"}
      false -> {:ok, Map.take(key, ~w(kty crv x y))}
    end
  end
  defp operator_key(_), do: {:error, "operator_key must be an EC P-256 public key"}

  defp lock(cluster_id) do
    ClusterFederation.for_cluster(cluster_id)
    |> ClusterFederation.with_lock()
    |> Repo.one()
  end

  defp view(%ClusterFederation{} = fed) do
    %{
      lease: %{id: fed.lease_id, expires_at: fed.lease_expires_at},
      generation: fed.generation,
      digest: fed.digest
    }
  end

  defp evict(cluster_id) do
    @cache.delete({:federated, cluster_id})
    @cache.delete({:narrowed, cluster_id})
    true
  end

  defp unwrap({:ok, res}), do: {:ok, res}
  defp unwrap({:error, {:error, _} = err}), do: err
  defp unwrap({:error, {:error, _, _} = err}), do: err
  defp unwrap({:error, err}), do: {:error, inspect(err)}
end
