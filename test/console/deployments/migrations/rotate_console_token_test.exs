defmodule Console.Deployments.Migrations.RotateConsoleTokenTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Schema.AccessToken
  alias Console.Deployments.Migrations.RotateConsoleToken
  alias Kazan.Apis.Apps.V1, as: AppsV1
  alias Kazan.Apis.Core.V1, as: CoreV1
  alias Kazan.Models.Apimachinery.Meta.V1, as: MetaV1

  @ns "plrl-console"

  describe "#run/1" do
    test "it rotates the token into the secret, the service and a restart, then wipes the old tokens" do
      %{bot: bot, svc: svc, old: [old1, old2]} = setup_console()
      kube(self())

      {:ok, res} = RotateConsoleToken.run()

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
      assert Base.decode64!(encoded) == fresh.token

      assert %{"tokenSecretRef" => %{"token" => token, "create" => true}, "consoleUrl" => "https://console"} =
               Jason.decode!(refetch(svc).helm.values)
      assert token == fresh.token

      assert_receive {:restart, "console-operator-controller", %{"spec" => %{"template" => %{"metadata" => %{"annotations" => annotations}}}}}
      assert Map.has_key?(annotations, "kubectl.kubernetes.io/restartedAt")

      # nothing leaks the token back out
      refute inspect(res) =~ fresh.token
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

      {:ok, res} = RotateConsoleToken.run()

      assert res.restarted == []
      [fresh] = Console.Repo.all(AccessToken.for_user(bot.id))
      assert_receive {:created, token}
      assert token == fresh.token
    end

    test "it leaves the old tokens alone when the secret can't be written, and drops the new one" do
      %{bot: bot, old: [old1, old2]} = setup_console()

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch"} -> {:error, %MetaV1.Status{code: 403}} end)

      assert {:error, {:secret, _}} = RotateConsoleToken.run()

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

      assert {:error, {:rollout, "console-operator-controller", _}} = RotateConsoleToken.run()

      ids = Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id)
      assert old1.id in ids
      assert old2.id in ids
    end

    test "it can skip the restart" do
      %{bot: bot} = setup_console()

      expect(Kube.Utils, :run, fn %Kazan.Request{method: "patch", path: "/api/v1" <> _} -> {:ok, %CoreV1.Secret{}} end)

      {:ok, res} = RotateConsoleToken.run(rollout: false)

      assert res.restarted == []
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 1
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
      before = refetch(svc).helm.values

      expect(Kube.Utils, :run, fn _ -> {:ok, %CoreV1.Secret{}} end)

      {:ok, res} = RotateConsoleToken.run(rollout: false)

      refute res.service_updated
      assert refetch(svc).helm.values == before
    end

    test "it won't rotate when it doesn't know where the secret is" do
      bot = bot("console")
      insert(:cluster, self: true)
      old = insert(:access_token, user: bot)

      assert {:error, _} = RotateConsoleToken.run()

      assert Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id) == [old.id]
    end

    test "it takes a namespace when there's no service" do
      bot = bot("console")
      insert(:cluster, self: true)
      insert(:access_token, user: bot)

      expect(Kube.Utils, :run, fn %Kazan.Request{path: "/api/v1/namespaces/elsewhere/secrets/console-auth-token"} ->
        {:ok, %CoreV1.Secret{}}
      end)

      {:ok, res} = RotateConsoleToken.run(namespace: "elsewhere", rollout: false)

      assert res.service_updated == false
      assert length(Console.Repo.all(AccessToken.for_user(bot.id))) == 1
    end
  end

  defp setup_console() do
    bot = bot("console")
    cluster = insert(:cluster, self: true)
    git = insert(:git_repository, url: "https://github.com/pluralsh/console.git")

    svc = insert(:service,
      name: "console-controller",
      namespace: @ns,
      cluster: cluster,
      repository: git,
      helm: %{values: Jason.encode!(%{consoleUrl: "https://console", tokenSecretRef: %{create: true, token: "old-token"}})}
    )

    %{bot: bot, svc: svc, old: insert_list(2, :access_token, user: bot)}
  end

  defp deployments() do
    %AppsV1.DeploymentList{items: [%AppsV1.Deployment{metadata: %MetaV1.ObjectMeta{name: "console-operator-controller"}}]}
  end

  defp kube(pid) do
    expect(Kube.Utils, :run, 3, fn
      %Kazan.Request{method: "patch", path: "/api/v1/namespaces/plrl-console/secrets/console-auth-token", body: body} ->
        send pid, {:secret, Jason.decode!(body)}
        {:ok, %CoreV1.Secret{}}
      %Kazan.Request{method: "get", path: "/apis/apps/v1/namespaces/plrl-console/deployments", query_params: params} ->
        assert params[:labelSelector] == "app.kubernetes.io/part-of=plural-deployment-controller" or
                 params["labelSelector"] == "app.kubernetes.io/part-of=plural-deployment-controller"
        {:ok, deployments()}
      %Kazan.Request{method: "patch", path: "/apis/apps/v1/namespaces/plrl-console/deployments/" <> name, body: body} ->
        send pid, {:restart, name, Jason.decode!(body)}
        {:ok, %AppsV1.Deployment{}}
    end)
  end
end
