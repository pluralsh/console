defmodule Console.Deployments.ClustersTest do
  # inserts the console bot and the global deployment settings, unique rows other modules in this group insert in the
  # other order: run at once, two of them deadlock, each holding the row the other waits on
  use Console.DataCase, async: true, group: :console_bot_and_deployment_settings
  use Mimic
  alias Console.PubSub
  alias Console.Deployments.{Clusters, Services, Settings, Compatibilities, Cron}
  alias Kazan.Apis.Core.V1, as: CoreV1
  import KubernetesScaffolds

  describe "#create_cluster/2" do
    test "it can create a new cluster record" do
      user = admin_user()
      provider = insert(:cluster_provider)
      self = insert(:cluster, self: true)
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        node_pools: [%{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}]
      }, user)

      assert cluster.name == "test"
      assert cluster.version == "1.25"
      assert cluster.provider_id == provider.id
      assert cluster.deploy_token
      assert cluster.token_readable
      assert cluster.project_id == Settings.default_project!().id

      assert_receive {:event, %PubSub.ClusterCreated{item: ^cluster}}

      [pool] = cluster.node_pools
      assert pool.name == "pool"
      assert pool.min_size == 1
      assert pool.max_size == 5
      assert pool.instance_type == "t5.large"

      %{service: svc} = Console.Repo.preload(cluster, [:service])
      assert svc.repository_id == provider.repository_id
      assert svc.name == "cluster-#{provider.name}-#{cluster.name}"
      assert svc.namespace == provider.namespace
      assert svc.cluster_id == self.id
      assert svc.protect

      {:ok, secrets} = Services.configuration(svc)
      assert secrets["clusterName"] == cluster.name
      assert secrets["version"] == cluster.version
      assert secrets["operatorNamespace"] == "plrl-deploy-operator"
      assert secrets["consoleUrl"] == Path.join(Console.conf(:ext_url), "ext/gql")
      assert secrets["deployToken"] == cluster.plain_deploy_token
      assert cluster.deploy_token == Console.Schema.TokenHash.hash(cluster.plain_deploy_token)
      assert secrets["clusterId"] == cluster.id
      [node_pool] = Jason.decode!(secrets["nodePools"])
      assert node_pool["name"] == pool.name
      assert node_pool["min_size"] == pool.min_size
      assert node_pool["max_size"] == pool.max_size
      assert node_pool["instance_type"] == "t5.large"

      [svc] = Clusters.services(cluster)

      assert svc.repository_id == git.id
      assert svc.git.ref == Console.Deployments.Settings.agent_ref()
      assert svc.git.folder == "charts/deployment-operator"
      assert svc.templated

      {:ok, %{"deployToken" => token, "url" => url} = secrets} = Services.configuration(svc)
      assert token == cluster.plain_deploy_token
      assert Clusters.get_by_deploy_token(token).id == cluster.id
      assert url == Path.join(Console.conf(:ext_url), "ext/gql")
      assert secrets["clusterId"] == cluster.id
      assert secrets["kasAddress"] == "wss://kas.example.com"

      [revision] = Clusters.revisions(cluster)
      assert revision.version == cluster.version
      assert length(revision.node_pools) == length(cluster.node_pools)
    end

    test "creating a new management cluster when cloud is enabled installs a controller service" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      expect(Console, :cloud?, fn -> true end)

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "mgmt",
        self: true
      }, user)

      assert cluster.name == "mgmt"
      assert cluster.deploy_token

      assert_receive {:event, %PubSub.ClusterCreated{item: ^cluster}}

      %{"console-controller" => svc} = Clusters.services(cluster) |> Map.new(& {&1.name, &1})

      assert svc.helm.url == "https://pluralsh.github.io/console"
      assert svc.helm.chart == "controller"
      assert svc.helm.version == "x.x.x"

      vals = Jason.decode!(Console.Schema.Service.Helm.values(svc.helm))
      assert vals["consoleUrl"]
      assert vals["tokenSecretRef"]["create"]
      assert vals["tokenSecretRef"]["token"]
    end

    test "it can create a new byok cluster record" do
      user = admin_user()
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        write_bindings: [%{group_id: insert(:group).id}]
      }, user)

      assert cluster.name == "test"
      assert cluster.deploy_token
      assert cluster.token_readable

      assert_receive {:event, %PubSub.ClusterCreated{item: ^cluster}}

      %{write_bindings: [userb, group]} = Console.Repo.preload(cluster, [:write_bindings])

      assert group.group_id
      assert userb.user_id == user.id

      [svc] = Clusters.services(cluster)

      assert svc.repository_id == git.id
      assert svc.git.ref == Console.Deployments.Settings.agent_ref()
      assert svc.git.folder == "charts/deployment-operator"
      assert svc.templated

      {:ok, %{"deployToken" => token, "url" => url} = secrets} = Services.configuration(svc)
      assert token == cluster.plain_deploy_token
      assert Clusters.get_by_deploy_token(token).id == cluster.id
      assert url == Path.join(Console.conf(:ext_url), "ext/gql")
      assert secrets["clusterId"] == cluster.id
      assert secrets["kasAddress"] == "wss://kas.example.com"
    end

    test "it can create a gcp cluster with cloud specific configs" do
      user = admin_user()
      provider = insert(:cluster_provider, cloud: "gcp")
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.31.4",
        provider_id: provider.id,
        cloud_settings: %{gcp: %{project: "test-project", network: "test", region: "us-east1"}},
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      assert cluster.name == "test"
      assert cluster.version == "1.31.4"

      %{service: svc} = Console.Repo.preload(cluster, [:service])
      {:ok, secrets} = Services.configuration(svc)
      assert secrets["project"] == "test-project"
      assert secrets["network"] == "test"
      assert secrets["region"] == "us-east1"
    end

    test "it can create a azure cluster with cloud specific configs" do
      user = admin_user()
      provider = insert(:cluster_provider, cloud: "azure")
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.30.0",
        provider_id: provider.id,
        cloud_settings: %{azure: %{location: "test", network: "test", resource_group: "test group", subscription_id: "test-subscription"}},
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      assert cluster.name == "test"
      assert cluster.version == "1.30.0"

      %{service: svc} = Console.Repo.preload(cluster, [:service])
      {:ok, secrets} = Services.configuration(svc)
      assert secrets["location"] == "test"
      assert secrets["network"] == "test"
      assert secrets["resourceGroup"] == "test group"
      assert secrets["subscriptionId"] == "test-subscription"
    end

    test "it can create an aws cluster with cloud specific configs" do
      user = admin_user()
      provider = insert(:cluster_provider, cloud: "aws")
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        cloud_settings: %{aws: %{region: "us-east-1"}},
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      assert cluster.name == "test"
      assert cluster.version == "1.25"

      %{service: svc} = Console.Repo.preload(cluster, [:service])
      {:ok, secrets} = Services.configuration(svc)
      assert secrets["region"] == "us-east-1"
    end

    test "it will correctly validate provider-specific k8s versions" do
      user = admin_user()
      provider = insert(:cluster_provider, cloud: "gcp")
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:error, _} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25.2",
        provider_id: provider.id,
        cloud_settings: %{gcp: %{project: "test-project", network: "test", region: "us-east1"}},
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)
    end

    test "it can create a new cluster record with a provider credential" do
      user = admin_user()
      provider = insert(:cluster_provider)
      cred = insert(:provider_credential, provider: provider)
      self = insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        credential_id: cred.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      assert cluster.name == "test"
      assert cluster.version == "1.25"
      assert cluster.provider_id == provider.id
      assert cluster.deploy_token
      assert cluster.token_readable

      assert_receive {:event, %PubSub.ClusterCreated{item: ^cluster}}

      [pool] = cluster.node_pools
      assert pool.name == "pool"
      assert pool.min_size == 1
      assert pool.max_size == 5
      assert pool.instance_type == "t5.large"

      %{service: svc} = Console.Repo.preload(cluster, [:service])
      assert svc.repository_id == provider.repository_id
      assert svc.name == "cluster-#{provider.name}-#{cred.name}-#{cluster.name}"
      assert svc.namespace == cred.namespace
      assert svc.cluster_id == self.id

      {:ok, secrets} = Services.configuration(svc)
      assert secrets["clusterName"] == cluster.name
      assert secrets["version"] == cluster.version
      assert secrets["operatorNamespace"] == "plrl-deploy-operator"
      assert secrets["consoleUrl"] == Path.join(Console.conf(:ext_url), "ext/gql")
      assert secrets["deployToken"] == cluster.plain_deploy_token
      assert secrets["clusterId"] == cluster.id
      assert Jason.decode!(secrets["credential"])["name"] == cred.name
      [node_pool] = Jason.decode!(secrets["nodePools"])
      assert node_pool["name"] == pool.name
      assert node_pool["min_size"] == pool.min_size
      assert node_pool["max_size"] == pool.max_size
      assert node_pool["instance_type"] == "t5.large"
    end

    test "it can overwrite agent helm values if specified" do
      user = admin_user()
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      insert(:deployment_settings, agent_helm_values: "bogus: values", deployer_repository: git)

      {:ok, cluster} = Clusters.create_cluster(%{name: "test"}, user)

      [svc] = Clusters.services(cluster)

      assert svc.repository_id == git.id
      assert svc.git.ref == Console.Deployments.Settings.agent_ref()
      assert svc.git.folder == "charts/deployment-operator"
      assert Console.Schema.Service.Helm.values(svc.helm) == "bogus: values"
    end

    test "it can template agent helm values if configured" do
      user = admin_user()
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      insert(:deployment_settings,
        agent_helm_values: "cluster:\n  name: {{ cluster.name }}\n",
        agent_helm_values_templateable: true,
        deployer_repository: git
      )

      {:ok, cluster} = Clusters.create_cluster(%{name: "test"}, user)

      [svc] = Clusters.services(cluster)

      assert svc.repository_id == git.id
      assert svc.git.ref == Console.Deployments.Settings.agent_ref()
      assert svc.git.folder == "charts/deployment-operator"
      assert Console.Schema.Service.Helm.values(svc.helm) == "cluster:\n  name: test\n"
    end

    test "it can template agent helm values with cluster tags, metadata and distro" do
      user = admin_user()
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      insert(:deployment_settings,
        agent_helm_values: """
        env: {{ cluster.tags.env }}
        region: {{ cluster.metadata.region }}
        distro: {{ cluster.distro }}
        {% if cluster.distro == "OPENSHIFT" %}openshift: true{% endif %}
        """,
        agent_helm_values_templateable: true,
        deployer_repository: git
      )

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        distro: :openshift,
        metadata: %{"region" => "us-east-1"},
        tags: [%{name: "env", value: "prod"}]
      }, user)

      [svc] = Clusters.services(cluster)

      assert Console.Schema.Service.Helm.values(svc.helm) == "env: prod\nregion: us-east-1\ndistro: OPENSHIFT\nopenshift: true\n"
    end

    test "it will error if the cluster limit is exceeded" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      insert(:cluster)

      expect(Console.Features, :cluster_max, fn -> 1 end)

      {:error, _} = Clusters.create_cluster(%{name: "test"}, user)

      expect(Console.Features, :cluster_max, fn -> 2 end)

      {:ok, _} = Clusters.create_cluster(%{name: "test"}, user)
    end

    test "it will respect project rbac" do
      user = insert(:user)
      proj = insert(:project, write_bindings: [%{user_id: user.id}])
      deployment_settings(read_bindings: [%{user_id: user.id}])

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        project_id: proj.id
      }, user)

      assert cluster.name == "test"
      assert cluster.project_id == proj.id
    end

    test "it can set a remediation workbench the creator can write" do
      user = admin_user()
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      workbench = insert(:workbench)

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        remediation_workbench_id: workbench.id
      }, user)

      assert cluster.remediation_workbench_id == workbench.id
    end

    test "creators cannot target a remediation workbench they cannot read" do
      user = insert(:user)
      deployment_settings(create_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: insert(:project))

      {:error, _} = Clusters.create_cluster(%{
        name: "test",
        remediation_workbench_id: workbench.id
      }, user)

      refute Clusters.get_cluster_by_handle("test")
    end

    test "creators cannot target a remediation workbench they can only read" do
      user = insert(:user)
      deployment_settings(create_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])

      {:error, _} = Clusters.create_cluster(%{
        name: "test",
        remediation_workbench_id: workbench.id
      }, user)

      refute Clusters.get_cluster_by_handle("test")
    end

    test "it will respect rbac" do
      user = insert(:user)
      deployment_settings(create_bindings: [%{user_id: user.id}])
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)

      {:ok, _} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      {:error, _} = Clusters.create_cluster(%{
        name: "another-test",
        version: "1.25",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, insert(:user))
    end
  end

  describe "#update_cluster/2" do
    test "it can create a new cluster record" do
      user = admin_user()
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, %{plain_deploy_token: plain} = cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      {:ok, cluster} = Clusters.update_cluster(%{
        version: "1.25",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)

      assert_receive {:event, %PubSub.ClusterUpdated{item: ^cluster}}

      [pool] = cluster.node_pools
      assert pool.min_size == 2
      %{service: svc} = Console.Repo.preload(cluster, [:service])

      {:ok, %{"version" => vsn, "nodePools" => pools, "clusterName" => name} = conf} = Services.configuration(svc)
      assert name == cluster.name
      # the token is hashed at rest, so updates must leave the plaintext the service was created with alone
      assert conf["deployToken"] == plain
      assert vsn == cluster.version
      [node_pool] = Jason.decode!(pools)
      assert node_pool["name"] == pool.name
      assert node_pool["min_size"] == pool.min_size
      assert node_pool["max_size"] == pool.max_size
      assert node_pool["instance_type"] == "t5.large"

      [revision, _] = Clusters.revisions(cluster)

      assert revision.version == cluster.version
      [np] = revision.node_pools
      assert np.name == pool.name
      assert np.min_size == pool.min_size
      assert np.max_size == pool.max_size
      assert np.instance_type == pool.instance_type

      {:error, _} = Clusters.update_cluster(%{
        version: "1.25",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, insert(:user))
    end

    test "it will validate that version changes don't exceed 1 minor version" do
      user = admin_user()
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      {:ok, cluster} = Clusters.update_cluster(%{
        version: "1.26",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)

      {:error, _} = Clusters.update_cluster(%{
        version: "1.28",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)
    end

    test "it will validate that version changes don't happen when others are pending" do
      user = admin_user()
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25.0",
        current_version: "1.25.0",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      assert cluster.current_version == "1.25.0"

      {:ok, cluster} = Clusters.update_cluster(%{
        version: "1.26.0",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)

      assert cluster.version == "1.26.0"

      {:error, _} = Clusters.update_cluster(%{
        version: "1.26.5",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)
    end

    test "it will validate that version changes don't exceed 1 minor version against current_version if present" do
      user = admin_user()
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.26",
        current_version: "1.26",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      {:ok, cluster} = Clusters.update_cluster(%{
        version: "1.27",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)

      {:error, _} = Clusters.update_cluster(%{
        version: "1.28",
        node_pools: [
          %{name: "pool", min_size: 2, max_size: 5, instance_type: "t5.large"}
        ]
      }, cluster.id, user)
    end

    test "it can update the underlying cluster service" do
      user = admin_user()
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.26",
        current_version: "1.26",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      new_git = insert(:git_repository, url: "https://github.com/pluralsh/custom-providers.git")

      {:ok, cluster} = Clusters.update_cluster(%{
        service: %{repository_id: new_git.id},
      }, cluster.id, user)

      %{service: svc} = Console.Repo.preload(cluster, [:service], force: true)

      assert svc.repository_id == new_git.id
    end

    test "nonwriters cannot update" do
      cluster = insert(:cluster)
      user = insert(:user)

      {:error, _} = Clusters.update_cluster(%{
        write_bindings: [%{user_id: user.id}]
      }, cluster.id, user)

      admin = admin_user()

      {:ok, cluster} = Clusters.update_cluster(%{
        write_bindings: [%{user_id: admin.id}]
      }, cluster.id, admin)

      assert Enum.find(cluster.write_bindings, & &1.user_id == admin.id)
    end

    test "writers cannot target a remediation workbench they can only read" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])

      {:error, _} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id
      }, cluster.id, user)

      refute Console.Repo.reload!(cluster).remediation_workbench_id
    end

    test "writers can target a remediation workbench they can write" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])

      {:ok, updated} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id
      }, cluster.id, user)

      assert updated.remediation_workbench_id == workbench.id
    end

    test "writers can set a remediation workbench they can write" do
      user = admin_user()
      cluster = insert(:cluster)
      workbench = insert(:workbench)

      {:ok, updated} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id,
        remediation: %{min_priority: :critical, window: 3600, max_jobs: 1}
      }, cluster.id, user)

      assert updated.remediation_workbench_id == workbench.id
      assert updated.remediation.min_priority == :critical
      assert updated.remediation.window == 3600
      assert updated.remediation.max_jobs == 1
    end

    test "admins can run remediation as a user who can read the workbench" do
      admin = admin_user()
      actor = insert(:user)
      cluster = insert(:cluster)
      workbench = insert(:workbench, read_bindings: [%{user_id: actor.id}])

      {:ok, updated} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id,
        remediation: %{user_id: actor.id, modes: %{budget: %{tokens: 50}}}
      }, cluster.id, admin)

      assert updated.remediation.user_id == actor.id
      assert updated.remediation.modes.budget.tokens == 50
    end

    test "writers can run remediation as themselves" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, write_bindings: [%{user_id: user.id}])

      {:ok, updated} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id,
        remediation: %{user_id: user.id, max_jobs: 2}
      }, cluster.id, user)

      assert updated.remediation.user_id == user.id
      assert updated.remediation.max_jobs == 2
    end

    test "writers cannot run remediation as another user" do
      user = insert(:user)
      other = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench,
        write_bindings: [%{user_id: user.id}],
        read_bindings: [%{user_id: other.id}]
      )

      assert {:error, "you can only run remediation as yourself"} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id,
        remediation: %{user_id: other.id}
      }, cluster.id, user)

      refute Console.Repo.reload!(cluster).remediation_workbench_id
    end

    test "admins cannot run remediation as a user who cannot read the workbench" do
      admin = admin_user()
      actor = insert(:user)
      cluster = insert(:cluster)
      workbench = insert(:workbench, project: insert(:project))

      assert {:error, "remediation user cannot read this workbench"} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id,
        remediation: %{user_id: actor.id}
      }, cluster.id, admin)

      refute Console.Repo.reload!(cluster).remediation_workbench_id
    end

    test "writers cannot target a remediation workbench they cannot read" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: insert(:project))

      {:error, _} = Clusters.update_cluster(%{
        remediation_workbench_id: workbench.id
      }, cluster.id, user)
    end
  end

  describe "#upsert_virtual_cluster/3" do
    test "it can create a new virtual cluster under a parent" do
      cluster = insert(:cluster, write_bindings: [%{user_id: insert(:user).id}])
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, virt} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
        write_bindings: [%{user_id: insert(:user).id}]
      }, cluster.id, admin_user())

      assert virt.parent_cluster_id == cluster.id
      assert virt.virtual
      assert virt.name == "new-cluster"
      assert virt.handle == "new-cluster"

      [svc] = Clusters.services(virt)

      assert svc.repository_id == git.id
      assert svc.git.ref == Console.Deployments.Settings.agent_ref()
      assert svc.git.folder == "charts/deployment-operator"
      assert svc.templated

      assert_receive {:event, %PubSub.ClusterCreated{item: ^virt}}
    end

    test "it can update a virtual cluster" do
      cluster = insert(:cluster)
      virt = insert(:cluster, virtual: true, parent_cluster: cluster, handle: "new-cluster")

      {:ok, updated} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
      }, cluster.id, admin_user())

      assert updated.id == virt.id
      assert updated.parent_cluster_id == cluster.id

      assert_receive {:event, %PubSub.ClusterUpdated{item: ^updated}}
    end

    test "it will error if no permissions" do
      cluster = insert(:cluster)

      {:error, _} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
      }, cluster.id, insert(:user))
    end

    test "it can set a remediation workbench the caller can write" do
      cluster = insert(:cluster)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      workbench = insert(:workbench)

      {:ok, virt} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
        remediation_workbench_id: workbench.id
      }, cluster.id, admin_user())

      assert virt.remediation_workbench_id == workbench.id

      other = insert(:workbench)
      {:ok, updated} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
        remediation_workbench_id: other.id
      }, cluster.id, admin_user())

      assert updated.id == virt.id
      assert updated.remediation_workbench_id == other.id
    end

    test "it rejects a remediation workbench the caller cannot read" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, project: insert(:project))

      {:error, _} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
        remediation_workbench_id: workbench.id
      }, cluster.id, user)

      refute Clusters.get_cluster_by_handle("new-cluster")

      insert(:cluster, virtual: true, parent_cluster: cluster, handle: "existing")

      {:error, _} = Clusters.upsert_virtual_cluster(%{
        name: "existing",
        remediation_workbench_id: workbench.id
      }, cluster.id, user)

      refute Clusters.get_cluster_by_handle!("existing").remediation_workbench_id
    end

    test "it rejects a remediation workbench the caller can only read" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      workbench = insert(:workbench, read_bindings: [%{user_id: user.id}])

      {:error, _} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
        remediation_workbench_id: workbench.id
      }, cluster.id, user)

      refute Clusters.get_cluster_by_handle("new-cluster")
    end

    test "it will not upsert existing non-virtual clusters" do
      cluster = insert(:cluster)
      insert(:cluster, handle: "new-cluster")

      {:error, _} = Clusters.upsert_virtual_cluster(%{
        name: "new-cluster",
      }, cluster.id, admin_user())
    end
  end

  describe "#rotate_deploy_token/1" do
    test "it will add a new deploy token for the cluster" do
      user = admin_user()
      bot("console")
      provider = insert(:cluster_provider)
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, cluster} = Clusters.create_cluster(%{
        name: "test",
        version: "1.25",
        provider_id: provider.id,
        node_pools: [
          %{name: "pool", min_size: 1, max_size: 5, instance_type: "t5.large"}
        ]
      }, user)

      {:ok, updated} = Clusters.rotate_deploy_token(cluster)

      refute updated.deploy_token == cluster.deploy_token
      assert updated.deploy_token == Console.Schema.TokenHash.hash(updated.plain_deploy_token)
      assert Clusters.get_by_deploy_token(cluster.plain_deploy_token).id == cluster.id
      assert Clusters.get_by_deploy_token(updated.plain_deploy_token).id == cluster.id
      refute Clusters.get_by_deploy_token(updated.deploy_token)

      [svc] = Clusters.services(updated)
      {:ok, secrets} = Services.configuration(svc)
      assert secrets["deployToken"] == updated.plain_deploy_token

      assert_receive {:event, %PubSub.ServiceUpdated{}}
    end
  end

  describe "#rotate_deploy_token/1 concurrency" do
    test "rotations from the same stale cluster don't collide, and every minted token stays valid" do
      bot("console")
      %{deploy_token: original} = cluster = insert(:cluster)
      stale = Console.Repo.get!(Console.Schema.Cluster, cluster.id)

      # both callers loaded the cluster before either rotated, eg two concurrent `deployToken` reads
      {:ok, first} = Clusters.rotate_deploy_token(stale)
      {:ok, second} = Clusters.rotate_deploy_token(stale)

      refute first.plain_deploy_token == second.plain_deploy_token
      for token <- [original, first.plain_deploy_token, second.plain_deploy_token],
        do: assert Clusters.get_by_deploy_token(token).id == cluster.id

      assert refetch(cluster).deploy_token == Console.Schema.TokenHash.hash(second.plain_deploy_token)
      retired = Console.Repo.all(Console.Schema.DeployToken.for_cluster(cluster.id)) |> Enum.map(& &1.token) |> Enum.sort()
      assert retired == Enum.sort([Console.Schema.TokenHash.hash(original), first.deploy_token])
    end
  end

  describe "deploy operator configuration" do
    setup do
      bot("console")
      insert(:cluster, self: true)
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")
      :ok
    end

    test "it refuses to update the operator's config without a plaintext token, leaving it intact" do
      {:ok, %{plain_deploy_token: plain} = cluster} = Clusters.create_cluster(%{name: "test", version: "1.25"}, admin_user())
      [svc] = Clusters.services(cluster)

      # a cluster read back from the db only has the hash
      stored = Console.Repo.get!(Console.Schema.Cluster, cluster.id)
      {:error, _} = Services.update_operator_service(stored, admin_user())

      {:ok, %{"deployToken" => token}} = Services.configuration(refetch(svc))
      assert token == plain
    end

    test "it never writes a hashed token into the operator's config" do
      {:ok, cluster} = Clusters.create_cluster(%{name: "test", version: "1.25"}, admin_user())
      [svc] = Clusters.services(cluster)

      {:error, _} = Services.update_operator_service(%{cluster | plain_deploy_token: cluster.deploy_token}, admin_user())

      {:ok, %{"deployToken" => token}} = Services.configuration(refetch(svc))
      assert token == cluster.plain_deploy_token
    end

    test "creating the operator service for a stored cluster mints a usable token" do
      cluster = insert(:cluster)

      {:ok, svc} = Services.operator_service(Console.Repo.get!(Console.Schema.Cluster, cluster.id), admin_user())

      {:ok, %{"deployToken" => token}} = Services.configuration(svc)
      assert "deploy-" <> _ = token
      assert Clusters.get_by_deploy_token(token).id == cluster.id
    end
  end

  describe "#delete_cluster/2" do
    test "users can delete clusters if they have write permissions" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      svc = insert(:service, cluster: cluster)

      {:ok, deleted} = Clusters.delete_cluster(cluster.id, user)

      assert deleted.id == cluster.id
      assert deleted.deleted_at

      assert refetch(svc).deleted_at

      assert_receive {:event, %PubSub.ClusterDeleted{item: ^deleted}}
    end

    test "it will prevent management cluster deletion" do
      user = insert(:user)
      cluster = insert(:cluster, self: true, write_bindings: [%{user_id: user.id}])

      {:error, _} = Clusters.delete_cluster(cluster.id, user)
    end

    test "it will prevent cluster deletion if protect is enabled" do
      user = insert(:user)
      cluster = insert(:cluster, protect: true, write_bindings: [%{user_id: user.id}])

      {:error, _} = Clusters.delete_cluster(cluster.id, user)
    end
  end

  describe "#detach_cluster/2" do
    test "users can detach clusters if they have write permissions" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      svc = insert(:service, cluster: cluster)

      {:ok, deleted} = Clusters.detach_cluster(cluster.id, user)

      assert deleted.id == cluster.id
      refute refetch(deleted)
      refute refetch(svc)

      assert_receive {:event, %PubSub.ClusterDeleted{item: ^deleted}}
    end

    test "it cannot detach with a global service within the cluster" do
      user = admin_user()
      cluster = insert(:cluster)
      service = insert(:service, cluster: cluster)
      global = insert(:global_service, service: service)
      insert(:service, owner: global)

      {:ok, deleted} = Clusters.detach_cluster(cluster.id, user)

      assert deleted.id == cluster.id
    end

    test "non-writers cannot detach" do
      user = insert(:user)
      cluster = insert(:cluster)

      {:error, _} = Clusters.detach_cluster(cluster.id, user)
    end
  end

  describe "#create_provider/2" do
    test "it will create a new capi provider deployment" do
      user = insert(:user)
      settings = deployment_settings(write_bindings: [%{user_id: user.id}])
      self = insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      assert provider.name == "aws-sandbox"
      assert provider.namespace == "plrl-capi-aws-sandbox"
      refute provider.repository_id
      assert provider.git.folder == "capi/clusters/aws"
      assert provider.git.ref == "main"

      %{service: svc} = Console.Repo.preload(provider, [:service])
      assert svc.repository_id == settings.artifact_repository_id
      assert svc.name == "capi-#{provider.name}"
      assert svc.git.folder == "capi/providers/aws"
      assert svc.git.ref == "main"
      assert svc.namespace == provider.namespace
      assert svc.cluster_id == self.id
      assert svc.protect

      {:ok, secrets} = Services.configuration(svc)
      assert secrets["accessKeyId"] == "aid"
      assert secrets["secretAccessKey"] == "sak"

      assert_receive {:event, %PubSub.ProviderCreated{item: ^provider}}

      {:error, _} = Clusters.create_provider(%{
        name: "aws-sandbox-two",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, insert(:user))
    end

    test "it will properly create a gcp provider" do
      user = insert(:user)
      settings = deployment_settings(write_bindings: [%{user_id: user.id}])
      self = insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "gcp",
        cloud_settings: %{gcp: %{application_credentials: "application-credentials"}}
      }, user)

      assert provider.name == "gcp"
      assert provider.namespace == "plrl-capi-gcp"
      refute provider.repository_id
      assert provider.git.folder == "capi/clusters/gcp"
      assert provider.git.ref == "main"

      %{service: svc} = Console.Repo.preload(provider, [:service])
      assert svc.repository_id == settings.artifact_repository_id
      assert svc.name == "capi-#{provider.name}"
      assert svc.git.folder == "capi/providers/gcp"
      assert svc.git.ref == "main"
      assert svc.namespace == provider.namespace
      assert svc.cluster_id == self.id

      {:ok, secrets} = Services.configuration(svc)
      assert secrets["applicationCredentials"] == "application-credentials"
      assert Base.decode64!(secrets["applicationCredentialsBase64"]) == "application-credentials"
    end

    test "it will properly create an azure provider" do
      user = insert(:user)
      settings = deployment_settings(write_bindings: [%{user_id: user.id}])
      self = insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "azure",
        cloud_settings: %{azure: %{tenant_id: "tenant", subscription_id: "sub", client_id: "client", client_secret: "secret"}}
      }, user)

      assert provider.name == "azure"
      assert provider.namespace == "plrl-capi-azure"
      refute provider.repository_id
      assert provider.git.folder == "capi/clusters/azure"
      assert provider.git.ref == "main"

      %{service: svc} = Console.Repo.preload(provider, [:service])
      assert svc.repository_id == settings.artifact_repository_id
      assert svc.name == "capi-#{provider.name}"
      assert svc.git.folder == "capi/providers/azure"
      assert svc.git.ref == "main"
      assert svc.namespace == provider.namespace
      assert svc.cluster_id == self.id

      {:ok, secrets} = Services.configuration(svc)
      assert secrets["subscriptionId"] == "sub"
      assert secrets["tenantId"] == "tenant"
      assert secrets["clientId"] == "client"
      assert secrets["clientSecret"] == "secret"
    end

    test "it will not create an azure provider on gcp management clusters" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      insert(:cluster, self: true, provider: build(:cluster_provider, cloud: "gcp"))

      {:error, _} = Clusters.create_provider(%{
        name: "azure",
        cloud_settings: %{azure: %{tenant_id: "tenant", subscription_id: "sub", client_id: "client", client_secret: "secret"}}
      }, user)
    end
  end

  describe "#control_plane/1" do
    test "it will use in-cluster config for self clusters" do
      cluster = insert(:cluster, self: true)
      expect(Kazan.Server, :in_cluster, fn -> %Kazan.Server{} end)

      assert Clusters.control_plane(cluster) == %Kazan.Server{}
    end

    test "it can use an uploaded kubeconfig" do
      cluster = insert(:cluster, kubeconfig: %{raw: Console.conf(:test_kubeconfig)})

      assert Clusters.control_plane(cluster) == Kazan.Server.from_kubeconfig_raw(Console.conf(:test_kubeconfig))
    end

    test "it can generate an agent kubeconfig" do
      console = insert(:user, email: "console@plural.sh")
      cluster = insert(:cluster, name: "cluster", provider: build(:cluster_provider, namespace: "test-provider"))

      server = Clusters.control_plane(cluster)
      assert server.url == "http://#{Console.conf(:kas_service)}/k8s-proxy"
      ["plrl", id, token] = String.split(server.auth.token, ":")
      assert id == cluster.id
      {:ok, _} = Console.Guardian.decode_and_verify(token)

      assert Console.authed_user(token).id == console.id
    end
  end

  describe "#update_provider/3" do
    test "it can update a cluster provider" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      {:ok, updated} = Clusters.update_provider(%{
        cloud_settings: %{aws: %{access_key_id: "aid2", secret_access_key: "sak2"}}
      }, provider.id, user)

      %{service: svc} = Console.Repo.preload(updated, [:service])
      {:ok, secrets} = Services.configuration(svc)
      assert secrets["accessKeyId"] == "aid2"
      assert secrets["secretAccessKey"] == "sak2"

      assert_receive {:event, %PubSub.ProviderUpdated{item: ^updated}}

      {:error, _} = Clusters.update_provider(%{
        cloud_settings: %{aws: %{access_key_id: "aid2", secret_access_key: "sak2"}}
      }, provider.id, insert(:user))
    end

    test "it can update the underlying provider service if desired" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      git = insert(:git_repository)

      {:ok, updated} = Clusters.update_provider(%{
        service: %{repository_id: git.id}
      }, provider.id, user)

      %{service: svc} = Console.Repo.preload(updated, [:service], force: true)

      assert svc.repository_id == git.id
    end
  end

  describe "#delete_provider/2" do
    test "it can delete a given cluster provider" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      {:ok, deleted} = Clusters.delete_provider(provider.id, user)

      assert deleted.id == provider.id
      assert deleted.deleted_at

      %{service: svc} = Console.Repo.preload(deleted, [:service])
      assert svc.deleted_at

      assert_receive {:event, %PubSub.ProviderDeleted{item: ^deleted}}
    end

    test "users w/o write permissions cannot delete" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      {:error, _} = Clusters.delete_provider(provider.id, insert(:user))
    end

    test "it cannot delete if there are any attached clusters" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      insert(:cluster, provider: provider)

      {:error, _} = Clusters.delete_provider(provider.id, user)
    end
  end

  describe "#create_provider_credential/3" do
    test "you can create credentials for a cluster provider if you have write access" do
      user = insert(:user)
      insert(:cluster, self: true)
      deployment_settings(write_bindings: [%{user_id: user.id}])

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, user)

      {:ok, cred} = Clusters.create_provider_credential(%{name: "cred", kind: "AwsStaticIdentity"}, provider.name, user)

      assert cred.provider_id == provider.id
      assert cred.namespace == "plrl-capi-#{provider.name}-#{cred.name}"

      assert_receive {:event, %PubSub.ProviderCredentialCreated{item: ^cred}}
    end

    test "you cannot create credentials for a cluster provider if you do not have write access" do
      user = insert(:user)
      deployment_settings()
      insert(:cluster, self: true)

      {:ok, provider} = Clusters.create_provider(%{
        name: "aws-sandbox",
        cloud_settings: %{aws: %{access_key_id: "aid", secret_access_key: "sak"}}
      }, admin_user())

      {:error, _} = Clusters.create_provider_credential(%{name: "cred", kind: "AwsStaticIdentity"}, provider.name, user)
    end
  end

  describe "#delete_provider_credential/2" do
    test "you can create credentials for a cluster provider if you have write access" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])
      cred = insert(:provider_credential)
      insert(:cluster, self: true)

      {:ok, deleted} = Clusters.delete_provider_credential(cred.id, user)

      assert deleted.id == cred.id
      refute refetch(deleted)

      assert_receive {:event, %PubSub.ProviderCredentialDeleted{item: ^deleted}}
    end

    test "you cannot create credentials for a cluster provider if you do not have write access" do
      user = insert(:user)
      cred = insert(:provider_credential)
      insert(:cluster, self: true)

      {:error, _} = Clusters.delete_provider_credential(cred.id, user)
    end
  end

  describe "#create_runtime_services/3" do
    test "it can create runtime services at cluster scope and overwrite at service scope" do
      cluster = insert(:cluster)

      {:ok, 1} = Clusters.create_runtime_services(%{services: [
        %{name: "ingress-nginx", version: "1.8.1"},
        %{name: "bogus", version: "2.0.0"}
      ]}, nil, cluster)

      [runtime] = Clusters.runtime_services(cluster)
      assert runtime.name == "ingress-nginx"
      assert runtime.version == "1.8.1"

      {:ok, 1} = Clusters.create_runtime_services(%{services: [
        %{name: "ingress-nginx", version: "1.9.1"},
        %{name: "bogus", version: "2.0.0"}
      ]}, nil, cluster)

      [runtime] = Clusters.runtime_services(cluster)
      assert runtime.name == "ingress-nginx"
      assert runtime.version == "1.9.1"

      svc = insert(:service, cluster: cluster)
      {:ok, 1} = Clusters.create_runtime_services(%{services: [
        %{name: "ingress-nginx", version: "1.9.1"},
        %{name: "bogus", version: "2.0.0"}
      ]}, svc.id, cluster)

      [runtime] = Clusters.runtime_services(cluster)
      assert runtime.name == "ingress-nginx"
      assert runtime.version == "1.9.1"
      assert runtime.service_id == svc.id
    end

    test "it can register deprecated custom resources too" do
      cluster = insert(:cluster)

      {:ok, 1} = Clusters.create_runtime_services(%{
        services: [
          %{name: "ingress-nginx", version: "1.8.1"},
          %{name: "bogus", version: "2.0.0"}
        ],
        deprecated: [
          %{group: "istio.io", version: "v1beta1", kind: "VirtualService", namespace: "default", name: "nginx", next_version: "v1"}
        ]
      }, nil, cluster)

      [runtime] = Clusters.runtime_services(cluster)
      assert runtime.name == "ingress-nginx"
      assert runtime.version == "1.8.1"

      %{deprecated_custom_resources: [dcr]} = Console.Repo.preload(cluster, [:deprecated_custom_resources])

      assert dcr.group == "istio.io"
      assert dcr.version == "v1beta1"
      assert dcr.kind == "VirtualService"
      assert dcr.namespace == "default"
      assert dcr.name == "nginx"
      assert dcr.next_version == "v1"
    end

    test "it can prune uneeded runtime services" do
      cluster = insert(:cluster)
      prune = insert(:runtime_service, name: "pruned", cluster: cluster)

      {:ok, 1} = Clusters.create_runtime_services(%{services: [
        %{name: "ingress-nginx", version: "1.8.1"},
        %{name: "bogus", version: "2.0.0"}
      ]}, nil, cluster)

      refute refetch(prune)
    end

    test "it can create with goofy semvers" do
      cluster = insert(:cluster)

      {:ok, 1} = Clusters.create_runtime_services(%{services: [
        %{name: "ingress-nginx", version: "v1.9.1"},
        %{name: "bogus", version: "2.0.0"}
      ]}, nil, cluster)

      [runtime] = Clusters.runtime_services(cluster)
      assert runtime.name == "ingress-nginx"
      assert runtime.version == "1.9.1"
    end

    test "it can handle cilium versions" do
      cluster = insert(:cluster)

      {:ok, 1} = Clusters.create_runtime_services(%{services: [
        %{name: "cilium", version: "1.18.0"}
      ]}, nil, cluster)

      [runtime] = Clusters.runtime_services(cluster)
      assert runtime.name == "cilium"
      assert runtime.version == "1.18.0"
      assert runtime.addon_version
    end
  end

  describe "#refresh_kubeconfig/2" do
    test "it will refresh for base capi clusters" do
      provider = insert(:cluster_provider)
      %{id: id} = cluster = insert(:cluster, provider: provider)
      expect(Clusters, :refresh_kubeconfig, fn %{id: ^id} -> :ok end)

      :ok = Clusters.refresh_kubeconfig(provider.namespace, cluster.name)
    end

    test "it will refresh for clusters created with credentials" do
      provider = insert(:cluster_provider)
      credential = insert(:provider_credential)
      %{id: id} = cluster = insert(:cluster, provider: provider, credential: credential)
      expect(Clusters, :refresh_kubeconfig, fn %{id: ^id} -> :ok end)

      :ok = Clusters.refresh_kubeconfig(credential.namespace, cluster.name)
    end
  end

  describe "#create_agent_migration/2" do
    test "admins can create agent migrations" do
      user = admin_user()

      {:ok, migration} = Clusters.create_agent_migration(%{ref: "agent-v0.3.30"}, user)

      assert migration.ref == "agent-v0.3.30"
      refute migration.completed

      assert_receive {:event, %PubSub.AgentMigrationCreated{item: ^migration}}
    end

    test "global writers can create agent migrations" do
      user = insert(:user)
      deployment_settings(write_bindings: [%{user_id: user.id}])

      {:ok, migration} = Clusters.create_agent_migration(%{ref: "agent-v0.3.30"}, user)

      assert migration.ref == "agent-v0.3.30"
      refute migration.completed

      assert_receive {:event, %PubSub.AgentMigrationCreated{item: ^migration}}
    end

    test "random users cannot create" do
      user = insert(:user)
      {:error, _} = Clusters.create_agent_migration(%{ref: "agent-v0.3.30"}, user)
    end
  end

  describe "#apply_migration/1" do
    test "it will rewire the git ref for all agent services in a fleet" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, _} = Clusters.create_cluster(%{name: "test"}, user)
      {:ok, _} = Clusters.create_cluster(%{name: "test2"}, user)

      migration = insert(:agent_migration)
      {:ok, completed} = Clusters.apply_migration(migration)

      assert completed.id == migration.id
      assert completed.completed

      [first, second] = Console.Schema.Service.agent()
                        |> Console.Repo.all()

      assert first.git.ref == migration.ref
      assert second.git.ref == migration.ref
    end

    test "it can apply helm vals migrations" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, _} = Clusters.create_cluster(%{name: "test"}, user)
      {:ok, _} = Clusters.create_cluster(%{name: "test2"}, user)

      migration = insert(:agent_migration, ref: nil, helm_values: "bogus: val")
      {:ok, completed} = Clusters.apply_migration(migration)

      assert completed.id == migration.id
      assert completed.completed

      [first, second] = Console.Schema.Service.agent()
                        |> Console.Repo.all()

      assert first.git.ref == Settings.agent_ref()
      assert Console.Schema.Service.Helm.values(first.helm) == "bogus: val"
      assert second.git.ref == Settings.agent_ref()
      assert Console.Schema.Service.Helm.values(second.helm) == "bogus: val"
    end

    test "it can template helm vals migrations" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      insert(:deployment_settings,
        agent_helm_values: "initial:\n  cluster: {{ cluster.name }}\n",
        agent_helm_values_templateable: true,
        deployer_repository: git
      )

      {:ok, _} = Clusters.create_cluster(%{name: "test"}, user)
      {:ok, _} = Clusters.create_cluster(%{name: "test2"}, user)

      migration =
        insert(:agent_migration,
          ref: nil,
          helm_values: "migrated:\n  cluster: {{ cluster.name }}\n"
        )

      {:ok, completed} = Clusters.apply_migration(migration)

      assert completed.id == migration.id
      assert completed.completed

      services =
        Console.Schema.Service.agent()
        |> Console.Repo.all()
        |> Console.Repo.preload([:cluster])
        |> Map.new(fn svc -> {svc.cluster.name, svc} end)

      assert Console.Schema.Service.Helm.values(services["test"].helm) == "migrated:\n  cluster: test\n"
      assert Console.Schema.Service.Helm.values(services["test2"].helm) == "migrated:\n  cluster: test2\n"
    end

    test "it can template helm vals migrations with cluster tags and distro" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      insert(:deployment_settings,
        agent_helm_values: "initial: true\n",
        agent_helm_values_templateable: true,
        deployer_repository: git
      )

      {:ok, _} = Clusters.create_cluster(%{name: "test", distro: :eks, tags: [%{name: "env", value: "prod"}]}, user)

      migration =
        insert(:agent_migration,
          ref: nil,
          helm_values: "env: {{ cluster.tags.env }}\ndistro: {{ cluster.distro }}\n"
        )

      {:ok, _} = Clusters.apply_migration(migration)

      [svc] = Console.Repo.all(Console.Schema.Service.agent())

      assert Console.Schema.Service.Helm.values(svc.helm) == "env: prod\ndistro: EKS\n"
    end

    test "it can migrate helm vals and ref" do
      user = admin_user()
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:git_repository, url: "https://github.com/pluralsh/deployment-operator.git")

      {:ok, _} = Clusters.create_cluster(%{name: "test"}, user)
      {:ok, _} = Clusters.create_cluster(%{name: "test2"}, user)

      migration = insert(:agent_migration, ref: "some/ref", helm_values: "bogus: val")
      {:ok, completed} = Clusters.apply_migration(migration)

      assert completed.id == migration.id
      assert completed.completed

      [first, second] = Console.Schema.Service.agent()
                        |> Console.Repo.all()

      assert first.git.ref == "some/ref"
      assert Console.Schema.Service.Helm.values(first.helm) == "bogus: val"
      assert second.git.ref == "some/ref"
      assert Console.Schema.Service.Helm.values(second.helm) == "bogus: val"
    end
  end

  describe "#ping/2" do
    test "the first ping marks the fleet as installed" do
      cluster = insert(:cluster)
      refute Clusters.installed?()

      {:ok, _} = Clusters.ping(%{distro: :eks, current_version: "1.25.1"}, cluster)

      assert Clusters.installed?()
    end

    test "it can register a ping on a cluster" do
      cluster = insert(:cluster)

      {:ok, pinged} = Clusters.ping(%{distro: :eks, current_version: "1.25.1"}, cluster)

      assert pinged.current_version == "1.25.1"
      assert pinged.distro == :eks

      assert_receive {:event, %PubSub.ClusterPinged{item: ^pinged}}
    end

    test "it can persist cluster insight components and node statistics" do
      cluster = insert(:cluster)

      {:ok, pinged} = Clusters.ping(%{
        distro: :eks,
        current_version: "1.25.1",
        node_statistics: [
          %{name: "node-1", pending_pods: 1, health: :healthy},
          %{name: "node-2", pending_pods: 2, health: :failed}
        ],
        insight_components: [
          %{group: "apps", version: "v1", kind: "Deployment", name: "test"}
        ]
      }, cluster)

      assert pinged.current_version == "1.25.1"
      assert pinged.distro == :eks

      [first, second] = pinged.node_statistics

      assert first.name == "node-1"
      assert first.pending_pods == 1
      assert first.health == :healthy
      assert second.name == "node-2"
      assert second.pending_pods == 2
      assert second.health == :failed

      [insight] = pinged.insight_components

      assert insight.group == "apps"
      assert insight.version == "v1"
      assert insight.kind == "Deployment"
      assert insight.name == "test"

      assert_receive {:event, %PubSub.ClusterPinged{item: ^pinged}}
    end

    test "it keeps insight components that are still reported when pruning" do
      cluster = insert(:cluster)
      stale = Timex.now() |> Timex.shift(hours: -5)
      component = insert(:cluster_insight_component,
        cluster: cluster,
        group: "apps",
        version: "v1",
        kind: "Deployment",
        namespace: "default",
        name: "test",
        insight: build(:ai_insight),
        inserted_at: stale,
        updated_at: stale
      )

      # the agent keeps reporting the same failing component on every ping
      {:ok, _} = Clusters.ping(%{
        insight_components: [
          %{group: "apps", version: "v1", kind: "Deployment", namespace: "default", name: "test"}
        ]
      }, cluster)

      Cron.prune_insight_components()

      assert refetched = refetch(component)
      assert refetched.insight_id == component.insight_id
    end

    test "it prunes the insight components of clusters that stopped pinging" do
      quiet = insert(:cluster, pinged_at: Timex.now() |> Timex.shift(hours: -5))
      active = insert(:cluster, pinged_at: Timex.now())
      stale = Timex.now() |> Timex.shift(hours: -5)
      gone = insert(:cluster_insight_component, cluster: quiet, inserted_at: stale, updated_at: stale)
      kept = insert(:cluster_insight_component, cluster: active, inserted_at: stale, updated_at: stale)

      Cron.prune_insight_components()

      refute refetch(gone)
      assert refetch(kept)
    end

    test "it stores the service managing an insight component, and drops malformed ids" do
      cluster = insert(:cluster)
      svc = insert(:service, cluster: cluster)
      gone = Ecto.UUID.generate()

      {:ok, _} = Clusters.ping(%{
        insight_components: [
          %{group: "apps", version: "v1", kind: "Deployment", namespace: "default", name: "managed", service_id: svc.id},
          %{group: "apps", version: "v1", kind: "Deployment", namespace: "default", name: "deleted", service_id: gone},
          %{group: "apps", version: "v1", kind: "Deployment", namespace: "default", name: "malformed", service_id: "not-a-uuid"},
          %{group: "apps", version: "v1", kind: "Deployment", namespace: "default", name: "unmanaged"}
        ]
      }, cluster)

      by_name = Console.Repo.all(Console.Schema.ClusterInsightComponent.for_cluster(cluster.id))
                |> Map.new(& {&1.name, &1.service_id})

      assert by_name == %{"managed" => svc.id, "deleted" => gone, "malformed" => nil, "unmanaged" => nil}
    end
  end

  describe "#install/1" do
    test "it can install the operator in a ready cluster" do
      bot("console")
      %{name: n, provider: %{namespace: ns}, deploy_token: old} = cluster =
          insert(:cluster, provider: insert(:cluster_provider))
      me = self()
      kubeconf_secret = "#{n}-kubeconfig"
      expect(Console.Cached.Cluster, :get, fn ^ns, ^n -> cluster(n) end)
      expect(Kube.Utils, :get_secret, fn ^ns, ^kubeconf_secret ->
        {:ok, %CoreV1.Secret{data: %{"value" => Base.encode64("kubeconfig")}}}
      end)
      expect(Console.Commands.Command, :cmd_tee, fn "plural", ["deployments", "install", "--url", _, "--token", t, "--force", "--chart-loc", _], _, [{"KUBECONFIG", f}, {"PLURAL_INSTALL_AGENT_CONFIRM", "true"}] ->
        send(me, {:token, t})
        case File.read(f) do
          {:ok, "kubeconfig"} -> {:ok, "yay"}
          err -> {:error, err}
        end
      end)

      {:ok, installed} = Clusters.install(cluster)

      assert installed.installed

      # deploy tokens are hashed at rest, so install mints a fresh one, keeping the old one valid for a grace period
      assert_receive {:token, t}
      refute t == old
      assert Clusters.get_by_deploy_token(t).id == cluster.id
      assert Clusters.get_by_deploy_token(old).id == cluster.id

      %{service_errors: []} = Repo.preload(installed, [:service_errors])
    end

    test "it will persist errors if any" do
      bot("console")
      %{name: n, provider: %{namespace: ns}} = cluster =
        insert(:cluster, provider: insert(:cluster_provider))
      kubeconf_secret = "#{n}-kubeconfig"
      expect(Console.Cached.Cluster, :get, fn ^ns, ^n -> cluster(n) end)
      expect(Kube.Utils, :get_secret, fn ^ns, ^kubeconf_secret ->
        {:ok, %CoreV1.Secret{data: %{"value" => Base.encode64("kubeconfig")}}}
      end)
      expect(Console.Commands.Plural, :install_cd, fn _, "deploy-" <> _, _, "kubeconfig" ->
        {:error, %Console.Commands.Tee{stdo: ["helm failure"]}}
      end)

      {:error, _} = Clusters.install(cluster)

      %{service_errors: [%{source: "bootstrap", message: msg}]} = Repo.preload(cluster, [:service_errors])
      assert msg == "helm failure"
    end
  end

  describe "#create_pinned_custom_resource/2" do
    test "admins can create a new pinned resource" do
      {:ok, pinned} = Clusters.create_pinned_custom_resource(%{
        kind: "ConstraintTemplate",
        group: "gatekeeper.sh",
        version: "v1beta1",
        name: "crd",
        namespaced: false,
        display_name: "Constraint Templates"
      }, admin_user())

      assert pinned.name == "crd"
      assert pinned.kind == "ConstraintTemplate"
      assert pinned.group == "gatekeeper.sh"
      assert pinned.version == "v1beta1"
      assert pinned.display_name == "Constraint Templates"
      refute pinned.namespaced
    end

    test "cluster writers can create a new pinned resource" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])
      {:ok, pinned} = Clusters.create_pinned_custom_resource(%{
        kind: "ConstraintTemplate",
        group: "gatekeeper.sh",
        version: "v1beta1",
        name: "crd",
        namespaced: false,
        display_name: "Constraint Templates",
        cluster_id: cluster.id
      }, user)

      assert pinned.kind == "ConstraintTemplate"
      assert pinned.group == "gatekeeper.sh"
      assert pinned.version == "v1beta1"
      assert pinned.display_name == "Constraint Templates"
      refute pinned.namespaced
    end

    test "non-writers cannot create" do
      {:error, _} = Clusters.create_pinned_custom_resource(%{
        kind: "ConstraintTemplate",
        group: "gatekeeper.sh",
        version: "v1beta1",
        namespaced: false,
        display_name: "Constraint Templates",
      }, insert(:user))
    end
  end

  describe "#delete_pinned_custom_resource/2" do
    test "admins can delete" do
      pcr = insert(:pinned_custom_resource)

      {:ok, deleted} = Clusters.delete_pinned_custom_resource(pcr.id, admin_user())

      assert deleted.id == pcr.id
      refute refetch(pcr)
    end
  end

  describe "#update_upgrade_plan/1" do
    test "it can update the upgrade plans for a cluster" do
      cluster = insert(:cluster)

      {:ok, updated} = Clusters.update_upgrade_plan(cluster)

      assert updated.id == cluster.id
      assert updated.upgrade_plan.deprecations
      assert updated.upgrade_plan.compatibilities
      assert updated.upgrade_plan.incompatibilities
    end
  end

  describe "#upgrade_plan/1" do
    test "it can get the upgrade plan for a cluster" do
      cluster = insert(:cluster, current_version: "1.33.1")
      insert(:runtime_service, cluster: cluster, name: "ingress-nginx", version: "1.13.0")

      %{blocking_addons: [blocker]} = Clusters.upgrade_plan(cluster)

      assert is_binary(blocker.fix.release_url)
      assert blocker.fix.version
      assert blocker.addon.name == "ingress-nginx"
    end
  end

  describe "allow_agents" do
    test "cluster writers cannot change whether a cluster allows agents" do
      user = insert(:user)
      cluster = insert(:cluster, write_bindings: [%{user_id: user.id}])

      {:error, "only admins can configure agent workloads"} =
        Clusters.update_cluster(%{allow_agents: true}, cluster.id, user)

      {:ok, updated} = Clusters.update_cluster(%{allow_agents: false, protect: true}, cluster.id, user)
      assert updated.protect
      refute Clusters.allow_agents?(updated)
    end

    test "cluster creators cannot allow agents" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:error, "only admins can configure agent workloads"} =
        Clusters.create_cluster(%{name: "test", project_id: project.id, allow_agents: true}, user)
    end

    test "admins can allow agents on a cluster" do
      cluster = insert(:cluster)

      {:ok, updated} = Clusters.update_cluster(%{allow_agents: true}, cluster.id, admin_user())

      assert updated.allow_agents
      assert Clusters.allow_agents?(updated)
    end

    test "clusters don't allow agents by default" do
      refute Clusters.allow_agents?(insert(:cluster))
    end

    test "the management cluster allows agents unless configured otherwise" do
      cluster = insert(:cluster, self: true)
      assert Clusters.allow_agents?(cluster)

      {:ok, cluster} = Clusters.update_cluster(%{allow_agents: false}, cluster.id, admin_user())
      refute Clusters.allow_agents?(cluster)
    end

    test "cluster writers cannot clear a disabled management cluster back to its default" do
      user = insert(:user)
      cluster = insert(:cluster, self: true, allow_agents: false, write_bindings: [%{user_id: user.id}])

      {:error, "only admins can configure agent workloads"} =
        Clusters.update_cluster(%{allow_agents: nil}, cluster.id, user)

      refute Clusters.allow_agents?(cluster)
    end

    test "cluster writers can clear a setting when it leaves agent workloads unchanged" do
      user = insert(:user)
      cluster = insert(:cluster, allow_agents: false, write_bindings: [%{user_id: user.id}])

      {:ok, updated} = Clusters.update_cluster(%{allow_agents: nil}, cluster.id, user)
      refute Clusters.allow_agents?(updated)
    end

    test "a project allows agents for all its clusters" do
      project = insert(:project, allow_agents: true)

      assert Clusters.allow_agents?(insert(:cluster, project: project))
      assert Clusters.allow_agents?(insert(:cluster, project: project, allow_agents: false))
    end
  end

  describe "#create_cluster_upgrade/2" do
    test "it can create an upgrade with addon and cloud addon steps" do
      user = admin_user()
      cluster = insert(:cluster, current_version: "1.31.1", write_bindings: [%{user_id: user.id}])
      insert(:runtime_service, cluster: cluster, name: "ingress-nginx", version: "1.11.0")
      insert(:cloud_addon, cluster: cluster, name: "coredns", version: "v1.10.1-eksbuild.38", distro: :eks)

      {:ok, upgrade} = Clusters.create_cluster_upgrade(cluster.id, user)

      assert upgrade.cluster_id == cluster.id
      assert upgrade.user_id == user.id
      assert upgrade.version == "1.32"

      assert refetch(cluster).current_upgrade_id == upgrade.id

      assert_receive {:event, %PubSub.ClusterUpgradeCreated{item: ^upgrade}}

      types = Enum.frequencies_by(upgrade.steps, & &1.type)

      assert types[:addon] == 1
      assert types[:cloud_addon] == 1
      assert types[:infrastructure] == 1
    end

    test "it does not allow creation of cluster upgrade if user cannot read the cluster" do
      user = insert(:user)
      cluster = insert(:cluster, current_version: "1.30.1")

      {:error, _} = Clusters.create_cluster_upgrade(cluster.id, user)
    end

    test "it errors if the upgrade plan is not ready" do
      user = admin_user()

      # the compatibility matrix is updated continuously, so derive a cluster version whose next
      # minor has no known coredns release instead of hardcoding one
      %{versions: [_ | _] = vsns} = Compatibilities.CloudAddOns.fetch("eks", "coredns")
      {addon_version, kube} =
        vsns
        |> Enum.flat_map(fn %{version: v, compatibilities: kube} -> Enum.map(kube || [], &{v, &1}) end)
        |> Enum.max_by(fn {_, kube} -> Version.parse!("#{kube}.0") end, Version)

      cluster = insert(:cluster, current_version: "#{kube}.1", write_bindings: [%{user_id: user.id}])
      insert(:cloud_addon, cluster: cluster, name: "coredns", version: addon_version, distro: :eks)

      {:error, msg} = Clusters.create_cluster_upgrade(cluster.id, user)

      assert msg =~ "upgrade plan is not ready"
      assert msg =~ "coredns"
    end
  end

  describe "#create_cluster_registration/2" do
    test "project writers can create registrations" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, reg} = Clusters.create_cluster_registration(%{machine_id: "blah", project_id: project.id}, user)

      assert reg.project_id == project.id
      assert reg.machine_id == "blah"
      assert reg.creator_id == user.id
    end

    test "bootstrap tokens can create registrations" do
      user = bootstrap_user()
      {:ok, reg} = Clusters.create_cluster_registration(%{machine_id: "blah"}, user)

      assert reg.project_id == user.bootstrap.project_id
      assert reg.machine_id == "blah"
      assert reg.creator_id == user.id
    end

    test "nonwriters cannot create" do
      user = insert(:user)
      project = insert(:project)

      {:error, _} = Clusters.create_cluster_registration(%{machine_id: "blah", project_id: project.id}, user)
    end

    test "it enforces machine id uniqueness" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, _} = Clusters.create_cluster_registration(%{machine_id: "blah", project_id: project.id}, user)
      {:error, _} = Clusters.create_cluster_registration(%{machine_id: "blah", project_id: project.id}, user)
    end
  end

  describe "#update_cluster_regstration/3" do
    test "project writers can update registrations" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      reg = insert(:cluster_registration, project: project)

      {:ok, reg} = Clusters.update_cluster_registration(%{
        name: "edge-1",
        tags: [%{name: "t", value: "v"}]
      }, reg.id, user)

      assert reg.name == "edge-1"
      assert reg.handle == "edge-1"
      [%{name: "t", value: "v"}] = reg.tags
    end

    test "you cannot chose existing cluster handles" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      reg = insert(:cluster_registration, project: project)
      insert(:cluster, handle: "edge-1")

      {:error, _} = Clusters.update_cluster_registration(%{
        name: "edge-1",
        tags: [%{name: "t", value: "v"}]
      }, reg.id, user)
    end

    test "nonwriters cannot update" do
      user = insert(:user)
      project = insert(:project)
      reg = insert(:cluster_registration, project: project)

      {:error, _} = Clusters.update_cluster_registration(%{
        name: "edge-1",
        tags: [%{name: "t", value: "v"}]
      }, reg.id, user)
    end
  end

  describe "#delete_cluster_registration/2" do
    test "creators can delete" do
      user = bootstrap_user()
      reg  = insert(:cluster_registration, creator: user)

      {:ok, del} = Clusters.delete_cluster_registration(reg.id, user)

      assert del.id == reg.id
      refute refetch(reg)
    end

    test "project writers can delete" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      reg = insert(:cluster_registration, project: project)

      {:ok, del} = Clusters.delete_cluster_registration(reg.id, user)

      assert del.id == reg.id
      refute refetch(reg)
    end

    test "nonwriters cannot delete" do
      user = insert(:user)
      project = insert(:project)
      reg = insert(:cluster_registration, project: project)

      {:error, _} = Clusters.delete_cluster_registration(reg.id, user)
    end
  end

  describe "#create_cluster_iso_image/2" do
    test "project writers can create isos" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, iso} = Clusters.create_cluster_iso_image(%{
        image: "image:1.2",
        registry: "dkr.plural.sh",
        project_id: project.id
      }, user)

      assert iso.project_id == project.id
      assert iso.image == "image:1.2"
      assert iso.registry == "dkr.plural.sh"
    end

    test "nonwriters cannot create" do
      user = insert(:user)
      project = insert(:project)

      {:error, _} = Clusters.create_cluster_iso_image(%{
        image: "image:1.2",
        registry: "dkr.plural.sh",
        project_id: project.id
      }, user)
    end
  end

  describe "#update_cluster_iso_image/3" do
    test "project writers can update registrations" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      iso = insert(:cluster_iso_image, project: project)

      {:ok, iso} = Clusters.update_cluster_iso_image(%{image: "image:latest"}, iso.id, user)

      assert iso.image == "image:latest"
    end

    test "nonwriters cannot update" do
      user = insert(:user)
      project = insert(:project)
      iso = insert(:cluster_iso_image, project: project)

      {:error, _} = Clusters.update_cluster_iso_image(%{image: "image:latest"}, iso.id, user)
    end
  end

  describe "#delete_cluster_iso_image/2" do
    test "creators can delete" do
      user = bootstrap_user()
      iso  = insert(:cluster_iso_image, creator: user, project: user.bootstrap.project)

      {:ok, del} = Clusters.delete_cluster_iso_image(iso.id, user)

      assert del.id == iso.id
      refute refetch(iso)
    end

    test "project writers can delete" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      iso = insert(:cluster_iso_image, project: project)

      {:ok, del} = Clusters.delete_cluster_iso_image(iso.id, user)

      assert del.id == iso.id
      refute refetch(iso)
    end

    test "nonwriters cannot delete" do
      user = insert(:user)
      project = insert(:project)
      iso = insert(:cluster_iso_image, project: project)

      {:error, _} = Clusters.delete_cluster_iso_image(iso.id, user)
    end
  end

  describe "#upsert_upgrade_plan_callout/2" do
    test "admins can upsert a new callout" do
      {:ok, callout} = Clusters.upsert_upgrade_plan_callout(%{
        name: "test",
        callouts: [%{addon: "ingress-nginx", template: "template"}],
        context: %{"some" => "context"}
      },  admin_user())
      assert callout.name == "test"
      assert callout.context == %{"some" => "context"}

      [%{addon: "ingress-nginx", template: "template"}] = callout.callouts
    end

    test "non admins cannot upsert" do
      {:error, _} = Clusters.upsert_upgrade_plan_callout(%{
        name: "test",
        callouts: [%{addon: "ingress-nginx", template: "template"}],
        context: %{"some" => "context"}
      }, insert(:user))
    end
  end

  describe "#delete_upgrade_plan_callout/2" do
    test "admins can delete a callout" do
      callout = insert(:upgrade_plan_callout)
      {:ok, deleted} = Clusters.delete_upgrade_plan_callout(callout.name, admin_user())

      assert deleted.id == callout.id
      refute refetch(callout)
    end

    test "non admins cannot delete" do
      callout = insert(:upgrade_plan_callout)
      {:error, _} = Clusters.delete_upgrade_plan_callout(callout.name, insert(:user))
    end
  end

  describe "#upsert_custom_compatibility_matrix/2" do
    test "admins can upsert a new matrix" do
      {:ok, matrix} = Clusters.upsert_custom_compatibility_matrix(%{
        name: "test",
        icon: "icon",
        git_url: "git@github.com:test/test.git",
        release_url: "https://github.com/test/test/releases/tag/v1.0.0",
        versions: [%{version: "1.0.0", chart_version: "1.0.0", kube: ["1.25"]}]
      }, admin_user())

      assert matrix.name == "test"
      assert matrix.icon == "icon"
      assert matrix.git_url == "git@github.com:test/test.git"
      assert matrix.release_url == "https://github.com/test/test/releases/tag/v1.0.0"

      [version] = matrix.versions
      assert version.version == "1.0.0"
      assert version.chart_version == "1.0.0"
      assert version.kube == ["1.25"]
    end

    test "non-admins cannot upsert" do
      {:error, _} = Clusters.upsert_custom_compatibility_matrix(%{
        name: "test",
        icon: "icon",
        git_url: "git@github.com:test/test.git",
        release_url: "https://github.com/test/test/releases/tag/v1.0.0",
        versions: [%{version: "1.0.0", chart_version: "1.0.0", kube: ["1.25"]}]
      }, insert(:user))
    end
  end

  describe "#delete_custom_compatibility_matrix/2" do
    test "admins can delete a matrix" do
      matrix = insert(:custom_compatibility_matrix)
      {:ok, deleted} = Clusters.delete_custom_compatibility_matrix(matrix.name, admin_user())

      assert deleted.id == matrix.id
      refute refetch(matrix)
    end

    test "non-admins cannot delete" do
      matrix = insert(:custom_compatibility_matrix)
      {:error, _} = Clusters.delete_custom_compatibility_matrix(matrix.name, insert(:user))
    end
  end
end
