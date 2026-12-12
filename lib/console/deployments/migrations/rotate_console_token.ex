defmodule Console.Deployments.Migrations.RotateConsoleToken do
  @moduledoc """
  Rotates the access token the console bot gives the console controller (the `controller` chart's Deployment,
  `console-operator-controller` with the chart's defaults), which is the token in its `console-auth-token` secret.

  This is a manual operation and nothing schedules it. Run it from an Elixir terminal on a console pod
  (`/app/bin/console remote`):

      Console.Deployments.Migrations.RotateConsoleToken.run()

  It does, in order:

  1. looks up where the token lives. The service that deploys the `controller` chart on the self cluster gives the
     namespace and `tokenSecretRef`. Whatever it's named, it's found by its chart. Without one, the secret is the
     chart's default `console-auth-token` / `access-token` in the console's own namespace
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

    * `:service` names the service to use, if the self cluster has more than one deploying the chart
    * `:namespace`, `:secret` and `:key` override what the service says
    * `:rollout_timeout` (ms, default 5 minutes) and `:poll_interval` (ms, default 5 seconds) bound the wait
    * `rollout: false` skips the restart. With nothing restarted, nothing has picked the new token up, so the old
      tokens are kept as well unless you also pass `wipe: true`

  The new token is never returned or logged.
  """
  alias Console.Repo
  alias Console.Schema.{AccessToken, Service}
  alias Console.Utils.Yaml
  alias Console.Deployments.{Clusters, Services}
  alias Console.Services.Users
  alias Kazan.Apis.Apps.V1, as: AppsV1
  alias Kazan.Apis.Core.V1, as: CoreV1

  require Logger

  @chart "controller"
  @default_namespace "plrl-console"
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
  defp rotate(%AccessToken{plain_token: token} = fresh, target, opts) do
    with {:ok, _} <- write_secret(target, token, fresh),
         {:ok, updated} <- update_service(target, token),
         {:ok, restarted} <- rollout(target, opts) do
      Logger.info "rotated the console token, secret #{target.namespace}/#{target.secret}"
      {:ok, Map.merge(target, %{service_updated: updated, restarted: restarted})}
    end
  end

  # Where the token lives. The service is optional: a controller installed some other way still has the chart's
  # default secret, in the console's namespace unless the caller says otherwise.
  defp target(opts) do
    with {:ok, svc} <- service(opts),
         {:ok, values} <- values(svc) do
      ref = values["tokenSecretRef"] || %{}

      {:ok, %{
        service: svc,
        values: values,
        namespace: opts[:namespace] || (svc && svc.namespace) || System.get_env("NAMESPACE") || @default_namespace,
        secret: opts[:secret] || ref["name"] || @secret,
        key: opts[:key] || ref["key"] || @key
      }}
    end
  end

  # the service deploying the controller chart on the self cluster, however it's named
  defp service(opts) do
    cluster = Clusters.local_cluster()

    case services(cluster, opts[:service]) do
      [%Service{} = svc] -> {:ok, svc}
      [] -> {:ok, nil}
      svcs -> {:error, "several services deploy the #{@chart} chart (#{Enum.map_join(svcs, ", ", & &1.name)}), pass :service to say which"}
    end
  end

  defp services(cluster, nil) do
    Service.for_cluster(cluster.id)
    |> Service.for_chart(@chart)
    |> Service.ordered(asc: :name)
    |> Repo.all()
  end
  defp services(cluster, name), do: List.wrap(Services.get_service_by_name(cluster.id, name))

  # JSON is YAML, so this reads both. The result is a map, which is all that's needed to find the token reference.
  defp values(%Service{name: name, helm: %Service.Helm{} = helm}) do
    case Service.Helm.values(helm) do
      values when is_binary(values) and values != "" ->
        case Yaml.decode(values) do
          {:ok, %{} = decoded} -> {:ok, decoded}
          _ -> {:error, "the #{name} service's helm values can't be parsed, so the token can't be updated in them safely"}
        end
      _ -> {:ok, %{}}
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
    updated = Map.put(values, "tokenSecretRef", Map.put(ref, "token", token))

    with {:ok, encoded} <- encode_values(svc, updated),
         {:ok, _} <- Services.update_service(%{helm: %{values: encoded}}, svc.id, Users.admin_bot()) do
      {:ok, true}
    else
      {:error, error} -> {:error, {:service, error}}
    end
  end
  defp update_service(_, _), do: {:ok, false}

  # written back the way it was stored: JSON stays JSON, anything else becomes YAML
  defp encode_values(%Service{helm: %Service.Helm{} = helm}, values) do
    case Jason.decode(Service.Helm.values(helm)) do
      {:ok, _} -> Jason.encode(values)
      _ -> Yaml.format(values)
    end
  end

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
      AccessToken.for_user(bot.id)
      |> AccessToken.excluding(keep)
      |> Repo.delete_all()

    # Authentication keeps a token's user for 30 minutes without checking the row again, and the cache is spread
    # across nodes, so a deleted token would keep working. Clearing it all costs a few refetches.
    if count > 0, do: Console.Cache.delete_all()

    count
  end
end
