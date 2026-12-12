defmodule Console.Deployments.Migrations.RotateConsoleTokenTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Schema.{AccessToken, TokenHash}
  alias Console.Deployments.Migrations.RotateConsoleToken
  alias Kazan.Apis.Apps.V1, as: AppsV1
  alias Kazan.Apis.Core.V1, as: CoreV1
  alias Kazan.Models.Apimachinery.Meta.V1, as: MetaV1

  @ns "plrl-console"
  @opts [poll_interval: 0]

  describe "#run/1" do
    test "it rotates the token into the secret, the service and a restart, then wipes the old tokens" do
      %{bot: bot, svc: svc, old: [old1, old2]} = setup_console()
      kube(self())

      {:ok, res} = RotateConsoleToken.run(@opts)

      assert res.namespace == @ns
      assert res.secret == "console-auth-token"
      assert res.key == "access-token"
      assert res.service_updated
      assert res.restarted == ["console-operator-controller"]
      assert res.tokens_deleted == 2

      # exactly the new token is left, and it's what's in the secret, the service and nothing else
      [fresh] = Console.Repo.all(AccessToken.for_user(bot.id))
      refute Enum.any?([old1, old2], & &1.token == fresh.token)
      refute refetch(old1)
      refute refetch(old2)

      assert_receive {:secret, %{"data" => %{"access-token" => encoded}}}
      # tokens are hashed at rest, the secret gets the plaintext
      plain = Base.decode64!(encoded)
      assert TokenHash.hash(plain) == fresh.token

      assert %{"tokenSecretRef" => %{"token" => token, "create" => true}, "consoleUrl" => "https://console"} =
               Jason.decode!(Console.Schema.Service.Helm.values(refetch(svc).helm))
      assert token == plain

      assert_receive {:restart, "console-operator-controller", %{"spec" => %{"template" => %{"metadata" => %{"annotations" => annotations}}}}}
      assert Map.has_key?(annotations, "kubectl.kubernetes.io/restartedAt")

      # the 5 calls kube/1 expects include two status reads: the first shows the old generation, so it had to wait

      # nothing leaks the token back out
      refute inspect(res) =~ plain
    end

    test "it creates the secret when it doesn't exist yet" do
      %{bot: bot} = setup_console()
      me = self()

      expect(Kube.Utils, :run, 2, fn
        %Kazan.Request{method: "patch", path: "/api/v1/namespaces/plrl-console/secrets/console-auth-token"} ->
          {:error, %MetaV1.Status{code: 404}}
        %Kazan.Request{method: "get"} -> {:ok, %AppsV1.DeploymentList{items: []}}
      end)
      expect(Kube.Utils, :create_secret, fn @ns, "console-auth-token", %{"access-token" => token} ->
        send me, {:created, token}
        {:ok, %CoreV1.Secret{}}
      end)

      # nothing to restart is a failure, so the old tokens stay; the secret did get written though
      assert {:error, {:rollout, :no_controller_deployment}} = RotateConsoleToken.run(@opts)

      assert_receive {:created, token}
      assert Console.Repo.one(AccessToken.by_token(token))
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 3
    end

    test "it leaves the old tokens alone when the secret can't be written, and drops the new one" do
      %{bot: bot, old: [old1, old2]} = setup_console()

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch"} -> {:error, %MetaV1.Status{code: 403}} end)

      assert {:error, {:secret, _}} = RotateConsoleToken.run(@opts)

      assert Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([old1.id, old2.id])
    end

    test "it keeps the old tokens when the restart fails, so the running controller still authenticates" do
      %{bot: bot, old: [old1, old2]} = setup_console()

      expect(Kube.Utils, :run, 3, fn
        %Kazan.Request{method: "patch", path: "/api/v1" <> _} -> {:ok, %CoreV1.Secret{}}
        %Kazan.Request{method: "get"} -> {:ok, deployments()}
        %Kazan.Request{method: "patch"} -> {:error, %MetaV1.Status{code: 500}}
      end)

      assert {:error, {:rollout, "console-operator-controller", _}} = RotateConsoleToken.run(@opts)

      ids = Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id)
      assert old1.id in ids
      assert old2.id in ids
    end

    test "it can skip the restart" do
      %{bot: bot} = setup_console()

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch", path: "/api/v1" <> _} -> {:ok, %CoreV1.Secret{}} end)

      {:ok, res} = RotateConsoleToken.run(rollout: false)

      # nothing restarted means nothing has the new token yet, so the old ones stay
      assert res.restarted == []
      assert res.tokens_deleted == 0
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 3
    end

    test "it can skip the restart and still wipe, when asked" do
      %{bot: bot} = setup_console()

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch", path: "/api/v1" <> _} -> {:ok, %CoreV1.Secret{}} end)

      {:ok, res} = RotateConsoleToken.run(rollout: false, wipe: true)

      assert res.tokens_deleted == 2
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 1
    end

    test "it keeps the old tokens when the rollout doesn't finish in time" do
      %{bot: bot, old: [old1, old2]} = setup_console()

      expect(Kube.Utils, :run, 3, fn
        %Kazan.Request{method: "patch", path: "/api/v1" <> _} -> {:ok, %CoreV1.Secret{}}
        %Kazan.Request{method: "get", path: "/apis/apps/v1/namespaces/plrl-console/deployments"} -> {:ok, deployments()}
        %Kazan.Request{method: "patch"} -> {:ok, rolled(2)}
      end)
      stub(Kube.Utils, :run, fn %Kazan.Request{method: "get"} -> {:ok, rolled(2, available: 1)} end)

      assert {:error, {:rollout, "console-operator-controller", :timeout}} =
               RotateConsoleToken.run(poll_interval: 1, rollout_timeout: 20)

      ids = Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id)
      assert old1.id in ids
      assert old2.id in ids
    end

    test "a deleted token stops authenticating at once, not after the cache expires" do
      %{old: [old1, _]} = setup_console()
      expect(Kube.Utils, :run, fn _ -> {:ok, %CoreV1.Secret{}} end)

      assert Console.Services.Users.get_by_token(old1.token)

      {:ok, _} = RotateConsoleToken.run(rollout: false, wipe: true)

      refute Console.Services.Users.get_by_token(old1.token)
    end

    test "it uses the secret the service's values name" do
      %{svc: svc} = setup_console()
      {:ok, _} = Console.Deployments.Services.update_service(%{
        helm: %{values: Jason.encode!(%{tokenSecretRef: %{create: true, token: "old", name: "my-token", key: "tok"}})}
      }, svc.id, Console.Services.Users.admin_bot())

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch", path: "/api/v1/namespaces/plrl-console/secrets/my-token", body: body} ->
        assert %{"data" => %{"tok" => _}} = Jason.decode!(body)
        {:ok, %CoreV1.Secret{}}
      end)

      {:ok, res} = RotateConsoleToken.run(rollout: false)

      assert res.secret == "my-token"
      assert res.key == "tok"
    end

    test "it doesn't touch a service whose values don't carry the token" do
      %{svc: svc} = setup_console()
      {:ok, _} = Console.Deployments.Services.update_service(%{
        helm: %{values: Jason.encode!(%{tokenSecretRef: %{create: false}})}
      }, svc.id, Console.Services.Users.admin_bot())
      before = Console.Schema.Service.Helm.values(refetch(svc).helm)

      expect(Kube.Utils, :run, fn _ -> {:ok, %CoreV1.Secret{}} end)

      {:ok, res} = RotateConsoleToken.run(rollout: false)

      refute res.service_updated
      assert Console.Schema.Service.Helm.values(refetch(svc).helm) == before
    end

    test "a controller with no inline values (an externally managed token secret) isn't an error" do
      %{svc: svc} = setup_console()
      {:ok, _} = Console.Deployments.Services.update_service(%{helm: %{values: nil}}, svc.id, Console.Services.Users.admin_bot())
      assert Console.Schema.Service.Helm.values(refetch(svc).helm) == nil

      expect(Kube.Utils, :run, fn _ -> {:ok, %CoreV1.Secret{}} end)

      assert {:ok, res} = RotateConsoleToken.run(rollout: false)
      refute res.service_updated
    end

    test "it falls back to the chart's secret in the console's namespace when there's no service" do
      bot = bot("console")
      insert(:cluster, self: true)
      insert(:access_token, user: bot)
      previous = System.get_env("NAMESPACE")
      System.put_env("NAMESPACE", "console-ns")
      on_exit(fn -> if previous, do: System.put_env("NAMESPACE", previous), else: System.delete_env("NAMESPACE") end)

      expect(Kube.Utils, :run, 3, fn
        %Kazan.Request{method: "patch", path: "/api/v1/namespaces/console-ns/secrets/console-auth-token", body: body} ->
          assert %{"data" => %{"access-token" => _}} = Jason.decode!(body)
          {:ok, %CoreV1.Secret{}}
        %Kazan.Request{method: "get", path: "/apis/apps/v1/namespaces/console-ns/deployments"} -> {:ok, deployments()}
        %Kazan.Request{method: "patch", path: "/apis/apps/v1/namespaces/console-ns/deployments/console-operator-controller"} ->
          {:ok, rolled(1)}
      end)
      stub(Kube.Utils, :run, fn %Kazan.Request{method: "get"} -> {:ok, rolled(1)} end)

      {:ok, res} = RotateConsoleToken.run(@opts)

      assert res.namespace == "console-ns"
      refute res.service_updated
      assert res.restarted == ["console-operator-controller"]
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 1
    end

    test "it asks which service when several deploy the chart, and takes one by name" do
      %{bot: bot, old: old, svc: svc} = setup_console()
      other = insert(:service, name: "other-controller", namespace: "elsewhere", cluster: Console.Repo.get!(Console.Schema.Cluster, svc.cluster_id),
        repository: Console.Repo.get!(Console.Schema.GitRepository, svc.repository_id),
        helm: %{chart: "controller", values: Jason.encode!(%{tokenSecretRef: %{create: false}})})

      assert {:error, msg} = RotateConsoleToken.run(@opts)
      assert msg =~ "console-operator"
      assert msg =~ "other-controller"
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == length(old)

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch", path: "/api/v1/namespaces/elsewhere/secrets/console-auth-token"} ->
        {:ok, %CoreV1.Secret{}}
      end)

      {:ok, res} = RotateConsoleToken.run(service: other.name, rollout: false)
      assert res.namespace == "elsewhere"
    end

    test "it updates yaml helm values too, and writes them back as yaml" do
      %{svc: svc} = setup_console()
      {:ok, _} = Console.Deployments.Services.update_service(%{
        helm: %{values: "consoleUrl: https://console\n# the controller's login\ntokenSecretRef:\n  create: true\n  token: old-token\n"}
      }, svc.id, Console.Services.Users.admin_bot())

      expect(Kube.Utils, :run, fn _ -> {:ok, %CoreV1.Secret{}} end)

      {:ok, res} = RotateConsoleToken.run(rollout: false)

      assert res.service_updated
      values = Console.Schema.Service.Helm.values(refetch(svc).helm)
      refute match?({:ok, _}, Jason.decode(values))
      assert {:ok, %{"consoleUrl" => "https://console", "tokenSecretRef" => %{"create" => true, "token" => token}}} =
               Console.Utils.Yaml.decode(values)
      refute token == "old-token"
    end

    test "it takes a namespace when there's no service" do
      bot = bot("console")
      insert(:cluster, self: true)
      insert(:access_token, user: bot)

      expect(Kube.Utils, :run, fn %Kazan.Request{path: "/api/v1/namespaces/elsewhere/secrets/console-auth-token"} ->
        {:ok, %CoreV1.Secret{}}
      end)

      {:ok, res} = RotateConsoleToken.run(namespace: "elsewhere", rollout: false, wipe: true)

      assert res.service_updated == false
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 1
    end
  end

  defp setup_console() do
    bot = bot("console")
    cluster = insert(:cluster, self: true)
    git = insert(:git_repository, url: "https://github.com/pluralsh/console.git")

    # named like the chart's own release, not like the Plural Cloud setup's; it's found by its chart
    svc = insert(:service,
      name: "console-operator",
      namespace: @ns,
      cluster: cluster,
      repository: git,
      helm: %{chart: "controller", values: Jason.encode!(%{consoleUrl: "https://console", tokenSecretRef: %{create: true, token: "old-token"}})}
    )

    %{bot: bot, svc: svc, old: insert_list(2, :access_token, user: bot)}
  end

  defp rolled(replicas, opts \\ []) do
    %AppsV1.Deployment{
      metadata: %MetaV1.ObjectMeta{name: "console-operator-controller", generation: 2},
      spec: %AppsV1.DeploymentSpec{replicas: replicas},
      status: %AppsV1.DeploymentStatus{
        observed_generation: Keyword.get(opts, :observed, 2),
        replicas: Keyword.get(opts, :replicas, replicas),
        updated_replicas: Keyword.get(opts, :updated, replicas),
        available_replicas: Keyword.get(opts, :available, replicas)
      }
    }
  end

  defp deployments() do
    %AppsV1.DeploymentList{items: [%AppsV1.Deployment{metadata: %MetaV1.ObjectMeta{name: "console-operator-controller"}}]}
  end

  defp kube(pid) do
    {:ok, reads} = Agent.start_link(fn -> 0 end)

    expect(Kube.Utils, :run, 5, fn
      %Kazan.Request{method: "patch", path: "/api/v1/namespaces/plrl-console/secrets/console-auth-token", body: body} ->
        send pid, {:secret, Jason.decode!(body)}
        {:ok, %CoreV1.Secret{}}
      %Kazan.Request{method: "get", path: "/apis/apps/v1/namespaces/plrl-console/deployments", query_params: params} ->
        assert params[:labelSelector] == "app.kubernetes.io/part-of=plural-deployment-controller" or
                 params["labelSelector"] == "app.kubernetes.io/part-of=plural-deployment-controller"
        {:ok, deployments()}
      %Kazan.Request{method: "patch", path: "/apis/apps/v1/namespaces/plrl-console/deployments/" <> name, body: body} ->
        send pid, {:restart, name, Jason.decode!(body)}
        {:ok, %AppsV1.Deployment{metadata: %MetaV1.ObjectMeta{name: name, generation: 2}}}
      %Kazan.Request{method: "get", path: "/apis/apps/v1/namespaces/plrl-console/deployments/console-operator-controller"} ->
        # the first read still shows the old generation and a surge pod, the second the finished rollout
        case Agent.get_and_update(reads, &{&1, &1 + 1}) do
          0 -> {:ok, rolled(2, observed: 1, updated: 1, replicas: 3)}
          _ -> {:ok, rolled(2)}
        end
    end)
  end
end
