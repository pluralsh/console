defmodule Console.Deployments.Migrations.RotateConsoleToken do
  @moduledoc """
  Rotates the access token the console bot gives the `console-controller` (the token in its `console-auth-token`
  secret).

  This is a manual operation and nothing schedules it. Run it from an Elixir terminal on a console pod
  (`/app/bin/console remote`):

      Console.Deployments.Migrations.RotateConsoleToken.run()

  It does, in order:

  1. looks up where the token lives, from the `console-controller` service on the self cluster (its namespace and
     `tokenSecretRef`), falling back to `console-auth-token` / `access-token`
  2. mints a new access token for the console bot
  3. writes it to that secret's key, leaving the rest of the secret alone
  4. writes it into the service's Helm values too, when they carry it (`tokenSecretRef.token`). Without that, the
     next sync of the service would put the old token back in the secret
  5. restarts the controller's Deployment (found by its chart's `part-of` label, so a renamed release still works)
     and waits for the new generation to finish rolling out. The controller reads the token from its environment,
     so its running pods keep the old one until they're replaced
  6. only then deletes the bot's other access tokens, and clears the token cache, which would otherwise keep
     accepting a deleted token for up to 30 minutes

  Old tokens are deleted last on purpose: if any earlier step fails, or the rollout doesn't finish, the old token
  still works and the controller keeps authenticating. Not finding a controller Deployment counts as a failure
  for the same reason. Running it again is safe. Each run mints a fresh token and ends by deleting all the others,
  including one a failed run left behind.

  Options:

    * `:namespace`, `:secret` and `:key` override what the service says
    * `:rollout_timeout` (ms, default 5 minutes) and `:poll_interval` (ms, default 5 seconds) bound the wait
    * `rollout: false` skips the restart. With nothing restarted, nothing has picked the new token up, so the old
      tokens are kept as well unless you also pass `wipe: true`

  The new token is never returned or logged.
  """
  import Ecto.Query, only: [from: 2]
  alias Console.Repo
  alias Console.Schema.{AccessToken, Service}
  alias Console.Deployments.{Clusters, Services}
  alias Console.Services.Users
  alias Kazan.Apis.Apps.V1, as: AppsV1
  alias Kazan.Apis.Core.V1, as: CoreV1

  require Logger

  @service "console-controller"
  @secret "console-auth-token"
  @key "access-token"
  @controller_selector "app.kubernetes.io/part-of=plural-deployment-controller"
  @restarted_at "kubectl.kubernetes.io/restartedAt"
  @rollout_timeout :timer.minutes(5)
  @poll_interval :timer.seconds(5)

  @type result :: %{
          namespace: binary,
          secret: binary,
          key: binary,
          service_updated: boolean,
          restarted: [binary],
          tokens_deleted: non_neg_integer
        }

  @spec run(keyword) :: {:ok, result} | {:error, term}
  def run(opts \\ []) do
    bot = Users.get_bot!("console")

    with {:ok, target} <- target(opts),
         {:ok, %AccessToken{} = fresh} <- Users.create_access_token(bot),
         {:ok, target} <- rotate(fresh, target, opts) do
      {:ok, target |> Map.drop([:service, :values]) |> Map.put(:tokens_deleted, maybe_wipe(bot, fresh, opts))}
    end
  end

  # runs everything that has to succeed before the old tokens can go
  defp rotate(%AccessToken{token: token} = fresh, target, opts) do
    with {:ok, _} <- write_secret(target, token, fresh),
         {:ok, updated} <- update_service(target, token),
         {:ok, restarted} <- rollout(target, opts) do
      Logger.info "rotated the console token, secret #{target.namespace}/#{target.secret}"
      {:ok, Map.merge(target, %{service_updated: updated, restarted: restarted})}
    end
  end

  # Where the token lives. The service is optional when the caller says where, so a console without one can still
  # rotate.
  defp target(opts) do
    case service() do
      %Service{} = svc ->
        with {:ok, values} <- values(svc) do
          ref = values["tokenSecretRef"] || %{}

          {:ok, %{
            service: svc,
            values: values,
            namespace: opts[:namespace] || svc.namespace,
            secret: opts[:secret] || ref["name"] || @secret,
            key: opts[:key] || ref["key"] || @key
          }}
        end
      nil ->
        case opts[:namespace] do
          ns when is_binary(ns) ->
            {:ok, %{service: nil, values: %{}, namespace: ns, secret: opts[:secret] || @secret, key: opts[:key] || @key}}
          _ ->
            {:error, "no #{@service} service on the self cluster, pass a :namespace to say where the secret is"}
        end
    end
  end

  defp service() do
    cluster = Clusters.local_cluster()
    Services.get_service_by_name(cluster.id, @service)
  end

  defp values(%Service{helm: %{values: values}}) when is_binary(values) and values != "" do
    case Jason.decode(values) do
      {:ok, %{} = decoded} -> {:ok, decoded}
      _ -> {:error, "the #{@service} service's helm values aren't JSON, so the token can't be updated in them safely"}
    end
  end
  defp values(_), do: {:ok, %{}}

  # the secret first, and the new token is removed again if it can't be written, so a failure leaves nothing behind
  defp write_secret(%{namespace: ns, secret: name, key: key}, token, %AccessToken{} = fresh) do
    case put_secret_key(ns, name, key, token) do
      {:ok, _} = ok -> ok
      {:error, error} ->
        Repo.delete(fresh)
        {:error, {:secret, error}}
    end
  end

  defp put_secret_key(ns, name, key, token) do
    patch = %Kazan.Request{
      method: "patch",
      path: "/api/v1/namespaces/#{ns}/secrets/#{name}",
      query_params: %{},
      content_type: "application/merge-patch+json",
      body: Jason.encode!(%{data: %{key => Base.encode64(token)}}),
      response_model: CoreV1.Secret
    }

    case Kube.Utils.run(patch) do
      {:error, %{code: 404}} -> Kube.Utils.create_secret(ns, name, %{key => token})
      other -> other
    end
  end

  # Keeps the service in step with the secret. Values that don't carry the token (the secret is managed some other
  # way) are left alone.
  defp update_service(%{service: %Service{} = svc, values: %{"tokenSecretRef" => %{"token" => _} = ref} = values}, token) do
    attrs = %{helm: %{values: Jason.encode!(Map.put(values, "tokenSecretRef", Map.put(ref, "token", token)))}}

    case Services.update_service(attrs, svc.id, Users.admin_bot()) do
      {:ok, _} -> {:ok, true}
      {:error, error} -> {:error, {:service, error}}
    end
  end
  defp update_service(_, _), do: {:ok, false}

  defp rollout(target, opts) do
    case Keyword.get(opts, :rollout, true) do
      false -> {:ok, []}
      _ -> restart(target.namespace, opts)
    end
  end

  defp restart(ns, opts) do
    list = AppsV1.list_namespaced_deployment!(ns, label_selector: @controller_selector)

    case Kube.Utils.run(list) do
      {:ok, %{items: [_ | _] = items}} ->
        Enum.reduce_while(items, {:ok, []}, fn %{metadata: %{name: name}}, {:ok, acc} ->
          case restart_and_wait(ns, name, opts) do
            :ok -> {:cont, {:ok, [name | acc]}}
            {:error, error} -> {:halt, {:error, {:rollout, name, error}}}
          end
        end)
      {:ok, _} -> {:error, {:rollout, :no_controller_deployment}}
      {:error, error} -> {:error, {:rollout, error}}
    end
  end

  defp restart_and_wait(ns, name, opts) do
    with {:ok, %{metadata: %{generation: generation}}} <- restart_deployment(ns, name) do
      deadline = System.monotonic_time(:millisecond) + Keyword.get(opts, :rollout_timeout, @rollout_timeout)
      await_rollout(ns, name, generation, deadline, Keyword.get(opts, :poll_interval, @poll_interval))
    end
  end

  # The patch bumped the Deployment's generation. It's rolled out once the controller has seen that generation and
  # every replica is on the new template and available, with none of the old ones left.
  defp await_rollout(ns, name, generation, deadline, interval) do
    case Kube.Utils.run(AppsV1.read_namespaced_deployment!(ns, name)) do
      {:ok, %AppsV1.Deployment{} = dep} ->
        cond do
          rolled_out?(dep, generation) -> :ok
          System.monotonic_time(:millisecond) >= deadline -> {:error, :timeout}
          true ->
            Process.sleep(interval)
            await_rollout(ns, name, generation, deadline, interval)
        end
      {:error, error} -> {:error, error}
    end
  end

  defp rolled_out?(%AppsV1.Deployment{spec: spec, status: status}, generation) do
    desired = (spec && spec.replicas) || 1
    status = status || %AppsV1.DeploymentStatus{}
    observed = status.observed_generation || 0

    observed >= (generation || 0) and
      (status.replicas || 0) == desired and
      (status.updated_replicas || 0) == desired and
      (status.available_replicas || 0) == desired
  end

  defp restart_deployment(ns, name) do
    patch = %{spec: %{template: %{metadata: %{annotations: %{@restarted_at => DateTime.to_iso8601(DateTime.utc_now())}}}}}

    Kube.Utils.run(%Kazan.Request{
      method: "patch",
      path: "/apis/apps/v1/namespaces/#{ns}/deployments/#{name}",
      query_params: %{},
      content_type: "application/strategic-merge-patch+json",
      body: Jason.encode!(patch),
      response_model: AppsV1.Deployment
    })
  end

  # Without a restart nothing has picked the new token up, so the old ones stay unless asked for.
  defp maybe_wipe(bot, fresh, opts) do
    case Keyword.get(opts, :rollout, true) do
      false -> if opts[:wipe], do: wipe_old(bot, fresh), else: 0
      _ -> wipe_old(bot, fresh)
    end
  end

  defp wipe_old(bot, %AccessToken{id: keep}) do
    {count, _} =
      from(t in AccessToken.for_user(bot.id), where: t.id != ^keep)
      |> Repo.delete_all()

    # Authentication keeps a token's user for 30 minutes without checking the row again, and the cache is spread
    # across nodes, so a deleted token would keep working. Clearing it all costs a few refetches.
    if count > 0, do: Console.Cache.delete_all()

    count
  end
end
