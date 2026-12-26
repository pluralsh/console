defmodule Console.Deployments.GlobalTest do
  use Console.DataCase, async: true
  alias Console.PubSub
  alias Console.Deployments.{Global, Services}

  describe "#create/3" do
    test "a token scoped to the global service and its new source can change the source" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      own = insert(:service, write_bindings: [%{user_id: user.id}])
      other = insert(:service, write_bindings: [%{user_id: user.id}])
      {:ok, global} = Global.create(%{name: "own", project_id: project.id}, own.id, user)
      scoped = fn scopes -> %{user | scopes: scopes, api: ["global.write"]} end

      # the source is checked against the token's service scopes, not its global ones
      {:error, _} = Global.update(%{service_id: other.id}, global.id, scoped.([build(:scope, api: "global.write", identifier: global.id)]))
      {:ok, updated} = Global.update(%{service_id: other.id}, global.id, scoped.([
        build(:scope, api: "global.write", identifier: global.id),
        build(:scope, api: "service.write", identifier: other.id)
      ]))
      assert updated.service_id == other.id
    end

    test "you need write access to the service you make global" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      hidden = insert(:service)
      own = insert(:service, write_bindings: [%{user_id: user.id}])

      {:error, _} = Global.create(%{name: "hidden", project_id: project.id}, hidden.id, user)
      refute Console.Repo.get_by(Console.Schema.GlobalService, service_id: hidden.id)

      {:ok, global} = Global.create(%{name: "own", project_id: project.id}, own.id, user)
      {:error, _} = Global.update(%{service_id: hidden.id}, global.id, user)
      {:ok, _} = Global.update(%{name: "renamed"}, global.id, user)
    end

    test "it can create a new global service record" do
      user = admin_user()
      svc = insert(:service)

      {:ok, global} = Global.create(%{name: "test", tags: [%{name: "name", value: "value"}]}, svc.id, user)

      assert global.service_id == svc.id
      assert global.cascade.delete

      [tag] = global.tags
      assert tag.name == "name"
      assert tag.value == "value"

      assert_receive {:event, %PubSub.GlobalServiceCreated{item: ^global}}
    end

    test "it can create template global services" do
      git = insert(:git_repository)

      {:ok, global} = Global.create(%{
        name: "templated",
        template: %{
          repository_id: git.id,
          git: %{ref: "main", folder: "k8s"},
          sync_config: %{create_namespace: false},
          name: "svc",
          namespace: "prod"
        }
      }, admin_user())

      assert global.name == "templated"
      assert global.template.repository_id == git.id
      assert global.template.git.ref == "main"
      assert global.template.git.folder == "k8s"
    end

    test "project writers can create project-scoped global services" do
      user = insert(:user)
      svc = insert(:service, write_bindings: [%{user_id: user.id}])
      project = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, global} = Global.create(%{
        name: "test",
        project_id: project.id,
        tags: [%{name: "name", value: "value"}]
      }, svc.id, user)

      assert global.service_id == svc.id
      assert global.project_id == project.id
      [tag] = global.tags
      assert tag.name == "name"
      assert tag.value == "value"

      assert_receive {:event, %PubSub.GlobalServiceCreated{item: ^global}}
    end

    test "it rejects global services with conflicting managed services" do
      cluster = insert(:cluster)
      existing_global = insert(:global_service)
      insert(:service, name: "conflicting", cluster: cluster, owner: existing_global)
      svc = insert(:service)
      error = "A global service managed service with the same name already exists on one or more clusters"

      assert {:error, ^error} = Global.create(%{name: "conflicting"}, svc.id, admin_user())
    end

    test "it creates global services with non-conflicting managed services on targeted clusters" do
      cluster = insert(:cluster)
      existing_global = insert(:global_service)
      insert(:service, name: "other-service", cluster: cluster, owner: existing_global)
      svc = insert(:service)

      assert {:ok, global} = Global.create(%{name: "new-service"}, svc.id, admin_user())

      assert global.name == "new-service"
      assert global.service_id == svc.id
      assert_receive {:event, %PubSub.GlobalServiceCreated{item: ^global}}
    end

    test "it creates template global services with non-conflicting managed services on targeted clusters" do
      git = insert(:git_repository)
      cluster = insert(:cluster)
      existing_global = insert(:global_service)
      insert(:service, name: "other-service", cluster: cluster, owner: existing_global)

      assert {:ok, global} =
        Global.create(%{
          name: "template-global",
          template: %{
            repository_id: git.id,
            git: %{ref: "main", folder: "k8s"},
            name: "new-service",
            namespace: "prod"
          }
        }, admin_user())

      assert global.name == "template-global"
      assert global.template.name == "new-service"
      assert_receive {:event, %PubSub.GlobalServiceCreated{item: ^global}}
    end

    test "it can create a template global service" do
      git = insert(:git_repository)
      {:ok, global} = Global.create(%{
        name: "templated",
        template: %{
          repository_id: git.id,
          git: %{ref: "main", folder: "k8s"},
          configuration: [%{name: "name", value: "value"}]
        }
      }, admin_user())

      assert global.name == "templated"

      {:ok, updated} = Global.update(%{
        template: %{
          repository_id: git.id,
          git: %{ref: "dev", folder: "k8s"},
          configuration: [%{name: "name", value: "value2"}]
        }
      }, global.id, admin_user())

      assert updated.template.git.ref == "dev"
      assert updated.template.revision_id == global.template.revision_id

      {:ok, deleted} = Global.delete(global.id, admin_user())

      assert deleted.id == global.id
    end
  end

  describe "service contexts in templates" do
    setup do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      hidden = insert(:service_context, project: insert(:project))
      readable = insert(:service_context, project: insert(:project, read_bindings: [%{user_id: user.id}]))
      tpl = fn contexts -> %{name: "svc", namespace: "svc", repository_id: insert(:git_repository).id, git: %{ref: "main", folder: "k8s"}, contexts: contexts} end
      {:ok, user: user, project: project, hidden: hidden, readable: readable, tpl: tpl}
    end

    test "a global service can only name contexts its writer can read, though names it has aren't rechecked",
        %{user: user, project: project, hidden: hidden, readable: readable, tpl: tpl} do
      attrs = %{name: "global", project_id: project.id}

      {:error, _} = Global.create(Map.put(attrs, :template, tpl.([hidden.name])), user)
      {:ok, global} = Global.create(Map.put(attrs, :template, tpl.([readable.name])), user)

      {:error, _} = Global.update(%{template: tpl.([readable.name, hidden.name])}, global.id, user)
      assert Console.Repo.preload(refetch(global), [:template]).template.contexts == [readable.name]

      {:ok, _} = Global.update(%{template: tpl.([readable.name, hidden.name])}, global.id, admin_user())
      {:ok, _} = Global.update(%{template: tpl.([hidden.name, readable.name])}, global.id, user)
      {:ok, _} = Global.update(%{template: tpl.([hidden.name])}, global.id, user)
    end

    test "a managed namespace can only name contexts its writer can read, though names it has aren't rechecked",
        %{user: user, project: project, hidden: hidden, readable: readable, tpl: tpl} do
      attrs = %{name: "dev", project_id: project.id}

      {:error, _} = Global.create_managed_namespace(Map.put(attrs, :service, tpl.([hidden.name])), user)
      {:ok, ns} = Global.create_managed_namespace(Map.put(attrs, :service, tpl.([readable.name])), user)

      {:error, _} = Global.update_managed_namespace(%{service: tpl.([readable.name, hidden.name])}, ns.id, user)
      assert Console.Repo.preload(refetch(ns), [:service]).service.contexts == [readable.name]

      {:ok, _} = Global.update_managed_namespace(%{service: tpl.([readable.name, hidden.name])}, ns.id, admin_user())
      {:ok, _} = Global.update_managed_namespace(%{service: tpl.([hidden.name, readable.name])}, ns.id, user)
    end

    test "names rendered per cluster only bind contexts of the global service's project", %{project: project} do
      insert(:user, bot_name: "console", roles: %{admin: true})
      cluster = insert(:cluster, project: project, tags: [%{name: "sync", value: "ctx"}])
      other = insert(:cluster, project: project, tags: [%{name: "sync", value: "ctx"}])
      insert(:service_context, name: "#{cluster.handle}-ctx", project: insert(:project))
      own = insert(:service_context, name: "#{other.handle}-ctx", project: project)
      literal = insert(:service_context, name: "literal", project: insert(:project))

      global = insert(:global_service,
        project: project,
        template: build(:service_template,
          repository_id: insert(:git_repository).id,
          name: "templated",
          namespace: "templated",
          git: %{ref: "main", folder: "k8s"},
          contexts: ["{{ cluster.handle }}-ctx", literal.name]
        ),
        context: build(:template_context, raw: %{}),
        tags: [%{name: "sync", value: "ctx"}]
      )

      :ok = Global.sync_clusters(global)

      bound = fn cluster ->
        Services.get_service_by_name(cluster.id, "templated")
        |> Console.Repo.preload(:context_bindings)
        |> Map.get(:context_bindings)
        |> MapSet.new(& &1.context_id)
      end

      assert bound.(cluster) == MapSet.new([literal.id])
      assert bound.(other) == MapSet.new([own.id, literal.id])
    end

    test "a global service without a project binds rendered names from any project" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      cluster = insert(:cluster, tags: [%{name: "sync", value: "unscoped"}])
      ctx = insert(:service_context, name: "#{cluster.handle}-ctx", project: insert(:project))

      global = insert(:global_service,
        template: build(:service_template,
          repository_id: insert(:git_repository).id,
          name: "unscoped",
          namespace: "unscoped",
          git: %{ref: "main", folder: "k8s"},
          contexts: ["{{ cluster.handle }}-ctx"]
        ),
        context: build(:template_context, raw: %{}),
        tags: [%{name: "sync", value: "unscoped"}]
      )

      :ok = Global.sync_clusters(global)

      %{context_bindings: [binding]} =
        Services.get_service_by_name(cluster.id, "unscoped")
        |> Console.Repo.preload(:context_bindings)

      assert binding.context_id == ctx.id
    end
  end

  describe "moving between projects" do
    test "a global service's project can only be changed or cleared with write where it ends up" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      other = insert(:project, write_bindings: [%{user_id: user.id}])
      global = insert(:global_service, project: project)

      {:error, _} = Global.update(%{project_id: nil}, global.id, user)
      {:error, _} = Global.update(%{project_id: insert(:project).id}, global.id, user)
      assert refetch(global).project_id == project.id

      {:ok, moved} = Global.update(%{project_id: other.id}, global.id, user)
      assert moved.project_id == other.id
    end

    test "a managed namespace's project can only be changed or cleared with write where it ends up" do
      user = insert(:user)
      project = insert(:project, write_bindings: [%{user_id: user.id}])
      ns = insert(:managed_namespace, project: project)

      {:error, _} = Global.update_managed_namespace(%{project_id: nil}, ns.id, user)
      {:error, _} = Global.update_managed_namespace(%{project_id: insert(:project).id}, ns.id, user)
      assert refetch(ns).project_id == project.id

      {:ok, _} = Global.update_managed_namespace(%{name: "renamed"}, ns.id, user)
    end
  end

  describe "#update/2" do
    test "an admin can update a global service" do
      global = insert(:global_service)

      {:ok, updated} = Global.update(%{distro: :eks}, global.id, admin_user())

      assert updated.distro == :eks

      assert_receive {:event, %PubSub.GlobalServiceUpdated{item: ^updated}}
    end
  end

  describe "#delete/2" do
    test "it can delete a global service and wipe ownership pointers" do
      global = insert(:global_service)
      svc = insert(:service, owner: global)

      {:ok, deleted} = Global.delete(global.id, admin_user())

      assert deleted.id == global.id
      refute refetch(svc).owner_id
      refute refetch(global)

      assert_receive {:event, %PubSub.GlobalServiceDeleted{item: ^deleted}}
    end

    test "if cascade.delete is true, will drain all owned services" do
      global = insert(:global_service, cascade: %{delete: true})
      svc = insert(:service, owner: global)

      {:ok, deleted} = Global.delete(global.id, admin_user())

      assert deleted.id == global.id
      assert refetch(svc).deleted_at
      refute refetch(global)

      assert_receive {:event, %PubSub.GlobalServiceDeleted{item: ^deleted}}
    end

    test "if cascade.detach is true, will detach all owned services" do
      global = insert(:global_service, cascade: %{detach: true})
      svc = insert(:service, owner: global)

      {:ok, deleted} = Global.delete(global.id, admin_user())

      assert deleted.id == global.id
      refute refetch(svc)
      refute refetch(global)

      assert_receive {:event, %PubSub.GlobalServiceDeleted{item: ^deleted}}
    end
  end

  describe "#sync_service/3" do
    test "if there's a difference between the services they will sync" do
      git = insert(:git_repository)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}],
        dependencies: [%{name: "cert-manager"}]
      }, insert(:cluster), admin)

      {:ok, dest} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "master", folder: "k8s"},
        configuration: [%{name: "name2", value: "value"}],
      }, insert(:cluster), admin)

      {:ok, synced} = Global.sync_service(source, dest, admin)

      assert synced.name == "source"
      assert synced.namespace == "my-service"
      assert synced.git.ref == "main"
      assert synced.git.folder == "k8s"
      assert synced.repository_id == git.id

      [dep] = synced.dependencies
      assert dep.name == "cert-manager"

      {:ok, secrets} = Services.configuration(synced)
      assert secrets["name"] == "value"
    end

    test "it will sync on helm differences too" do
      git = insert(:git_repository)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        helm: %{chart: "my-chart", version: "0.1.1"},
        configuration: [%{name: "name", value: "value"}]
      }, insert(:cluster), admin)

      {:ok, dest} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        helm: %{chart: "my-chart", version: "0.1.0"},
        configuration: [%{name: "name", value: "value"}]
      }, insert(:cluster), admin)

      {:ok, synced} = Global.sync_service(source, dest, admin)

      assert synced.name == "source"
      assert synced.namespace == "my-service"
      assert synced.git.ref == "main"
      assert synced.git.folder == "k8s"
      assert synced.helm.version == "0.1.1"
      assert synced.repository_id == git.id

      {:ok, secrets} = Services.configuration(synced)
      assert secrets["name"] == "value"
    end

    test "if there's no difference they won't sync" do
      git = insert(:git_repository)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}],
        dependencies: [%{name: "cert-manager"}]
      }, insert(:cluster), admin)

      {:ok, %{id: id} = dest} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}],
        dependencies: [%{name: "cert-manager"}]
      }, insert(:cluster), admin)

      %{id: ^id} = Global.sync_service(source, dest, admin)
    end

    test "it can sync a template global service" do
      git = insert(:git_repository)
      global = insert(:global_service,
        template: %{repository_id: git.id, git: %{ref: "main", folder: "/"}, name: "svc", namespace: "prod"})
      service = insert(:service, name: "svc", namespace: "prod", git: %{ref: "master", folder: "/k8s"})

      {:ok, synced} = Global.sync_service(global, refetch(service), admin_user())

      assert synced.id == service.id
      assert synced.repository_id == git.id
      assert synced.git.ref == "main"
      assert synced.git.folder == "/"
    end

    test "it can sync a template global service with sources" do
      git = insert(:git_repository)
      global = insert(:global_service,
        template: %{
          repository_id: git.id,
          git: %{ref: "main", folder: "/"},
          name: "svc",
          namespace: "prod",
          sources: [%{path: "k8s/sources/git", repository_id: git.id, git: %{ref: "main", folder: "/k8s"}}]
        }
      )
      service = insert(:service, name: "svc", namespace: "prod", git: %{ref: "master", folder: "/k8s"})

      {:ok, synced} = Global.sync_service(global, refetch(service), admin_user())

      assert synced.id == service.id
      assert synced.repository_id == git.id
      assert synced.git.ref == "main"
      assert synced.git.folder == "/"
      assert hd(synced.sources).path == "k8s/sources/git"
      assert hd(synced.sources).repository_id == git.id
      assert hd(synced.sources).git.ref == "main"
      assert hd(synced.sources).git.folder == "/k8s"

      %{id: id} = Global.sync_service(global, refetch(service), admin_user())
      assert id == service.id
    end

    test "it can sync a template global service with renderers" do
      git = insert(:git_repository)
      global = insert(:global_service,
        template: %{
          repository_id: git.id,
          git: %{ref: "main", folder: "/"},
          name: "svc",
          namespace: "prod",
          renderers: [%{path: "k8s/renderers/helm", type: :helm}]
        }
      )
      service = insert(:service, name: "svc", namespace: "prod", git: %{ref: "master", folder: "/k8s"})

      {:ok, synced} = Global.sync_service(global, refetch(service), admin_user())

      assert synced.id == service.id
      assert synced.repository_id == git.id
      assert synced.git.ref == "main"
      assert synced.git.folder == "/"
      assert hd(synced.renderers).path == "k8s/renderers/helm"
      assert hd(synced.renderers).type == :helm

      %{id: id} = Global.sync_service(global, refetch(service), admin_user())
      assert id == service.id
    end

    test "it can sync a template global service with configuration" do
      git = insert(:git_repository)
      admin = admin_user()
      {:ok, global} = Global.create(%{
        name: "templated",
        template: %{
          name: "svc",
          namespace: "prod",
          repository_id: git.id,
          git: %{ref: "main", folder: "k8s"},
          configuration: [%{name: "name", value: "value"}]
        }
      }, admin)

      service = insert(:service, name: "svc", namespace: "prod", git: %{ref: "master", folder: "/k8s"})

      {:ok, synced} = Global.sync_service(global, refetch(service), admin)

      assert synced.id == service.id
      assert synced.repository_id == git.id
      assert synced.git.ref == "main"
      assert synced.git.folder == "k8s"

      {:ok, secrets} = Services.configuration(synced)
      assert map_size(secrets) == 1
      assert secrets["name"] == "value"

      %{id: id} = Global.sync_service(global, refetch(service), admin)
      assert id == service.id
    end
  end

  describe "#create_managed_namespace/2" do
    test "admins can create managed namespaces" do
      repo = insert(:git_repository)

      {:ok, ns} = Global.create_managed_namespace(%{
        name: "dev",
        labels: %{"some" => "label"},
        service: %{
          repository_id: repo.id,
          git: %{ref: "main", folder: "runtime"},
          configuration: [%{name: "test", value: "secret"}]
        }
      }, admin_user())

      assert ns.name == "dev"
      assert ns.labels["some"] == "label"
      assert ns.service.repository_id == repo.id
      assert ns.service.git.ref == "main"
      assert ns.service.git.folder == "runtime"

      {:ok, %{"test" => "secret"}} = Global.configuration(ns.service)

      assert_receive {:event, %PubSub.ManagedNamespaceCreated{item: ^ns}}
    end

    test "non-admins cannot create" do
      repo = insert(:git_repository)

      {:error, _} = Global.create_managed_namespace(%{
        name: "dev",
        labels: %{"some" => "label"},
        service: %{
          repository_id: repo.id,
          git: %{ref: "main", folder: "runtime"}
        }
      }, insert(:user))
    end
  end

  describe "#update_managed_namespace/3" do
    test "admins can update managed namespaces" do
      repo = insert(:git_repository)
      ns = insert(:managed_namespace)

      {:ok, updated} = Global.update_managed_namespace(%{
        name: "dev",
        labels: %{"some" => "label"},
        service: %{
          repository_id: repo.id,
          git: %{ref: "main", folder: "runtime"}
        }
      }, ns.id, admin_user())

      assert updated.id == ns.id
      assert updated.name == "dev"
      assert updated.labels["some"] == "label"
      assert updated.service.repository_id == repo.id
      assert updated.service.git.ref == "main"
      assert updated.service.git.folder == "runtime"

      assert_receive {:event, %PubSub.ManagedNamespaceUpdated{item: ^updated}}
    end

    test "non-admins cannot update" do
      repo = insert(:git_repository)
      ns = insert(:managed_namespace)

      {:error, _} = Global.update_managed_namespace(%{
        name: "dev",
        labels: %{"some" => "label"},
        service: %{
          repository_id: repo.id,
          git: %{ref: "main", folder: "runtime"}
        }
      }, ns.id, insert(:user))
    end
  end

  describe "#delete_managed_namespace/2" do
    test "admins can delete managed namespaces" do
      ns = insert(:managed_namespace)

      {:ok, deleted} = Global.delete_managed_namespace(ns.id, admin_user())

      assert deleted.id == ns.id
      assert deleted.deleted_at

      assert_receive {:event, %PubSub.ManagedNamespaceDeleted{item: ^deleted}}
    end

    test "non-admins cannot delete" do
      ns = insert(:managed_namespace)

      {:error, _} = Global.delete_managed_namespace(ns.id, insert(:user))
    end
  end

  describe "#diff/2" do
    test "it returns false if targets have all the same relevant config" do
      svc = insert(:service,
        helm: %{chart: "test", version: "0.4.0", repository: %{name: "chart", namespace: "infra"}},
        templated: true,
        protect: false,
        namespace: "test"
      )

      template = insert(:service_template,
        repository: svc.repository,
        helm: %{chart: "test", version: "0.4.0", repository: %{name: "chart", namespace: "infra"}},
        templated: true,
        git: svc.git,
        namespace: "test"
      )

      refute Global.diff?(template, Console.Repo.preload(svc, [:contexts]))
    end
  end
end

defmodule Console.Deployments.GlobalSyncTest do
  use Console.DataCase, async: false
  alias Console.Deployments.{Global, Services}

  describe "#sync_clusters/1" do
    test "it will sync to all targeted clusters" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}]
      }, cluster, admin)

      global = insert(:global_service,
        service: source,
        provider: cluster.provider,
        tags: [%{name: "sync", value: "test"}],
        cascade: %{delete: true}
      )
      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      ignore1 = insert(:cluster, provider: cluster.provider)
      ignore2 = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      svc = insert(:service, owner: global, cluster: ignore1)
      keep = insert(:service, name: "source", owner: global, cluster: sync2)

      :ok = Global.sync_clusters(global)

      refute Services.get_service_by_name(ignore1.id, "source")
      refute Services.get_service_by_name(ignore2.id, "source")

      synced = Services.get_service_by_name(sync.id, "source")
      refute Global.diff?(source, synced)

      keep = refetch(keep)
      refute keep.deleted_at
      refute Global.diff?(source, keep)

      assert refetch(svc).deleted_at

      :ok = Global.sync_clusters(global)

      for cluster <- [sync, sync2] do
        synced = Services.get_service_by_name(cluster.id, "source")
        refute Global.diff?(source, synced)
        refute synced.deleted_at
      end
    end

    test "it will sync to all targeted clusters with ignored clusters" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}]
      }, cluster, admin)


      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync3 = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      ignore1 = insert(:cluster, provider: cluster.provider)
      ignore2 = insert(:cluster, tags: [%{name: "sync", value: "test"}])

      global = insert(:global_service,
        service: source,
        provider: cluster.provider,
        tags: [%{name: "sync", value: "test"}],
        cascade: %{delete: true},
        ignore_clusters: [sync3.id]
      )

      svc = insert(:service, owner: global, cluster: ignore1)
      keep = insert(:service, name: "source", owner: global, cluster: sync2)

      :ok = Global.sync_clusters(global)

      refute Services.get_service_by_name(ignore1.id, "source")
      refute Services.get_service_by_name(ignore2.id, "source")
      refute Services.get_service_by_name(sync3.id, "source")

      synced = Services.get_service_by_name(sync.id, "source")
      refute Global.diff?(source, synced)

      keep = refetch(keep)
      refute keep.deleted_at
      refute Global.diff?(source, keep)

      assert refetch(svc).deleted_at

      :ok = Global.sync_clusters(global)

      for cluster <- [sync, sync2] do
        synced = Services.get_service_by_name(cluster.id, "source")
        refute Global.diff?(source, synced)
        refute synced.deleted_at
      end
    end

    test "it will sync by distro" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}]
      }, cluster, admin)

      global = insert(:global_service, service: source, distro: :eks, tags: [%{name: "sync", value: "test"}])
      sync = insert(:cluster, distro: :eks, tags: [%{name: "sync", value: "test"}])
      ignore1 = insert(:cluster, distro: :eks)
      ignore2 = insert(:cluster, distro: :k3s, tags: [%{name: "sync", value: "test"}])

      :ok = Global.sync_clusters(global)

      refute Services.get_service_by_name(ignore1.id, "source")
      refute Services.get_service_by_name(ignore2.id, "source")

      synced = Services.get_service_by_name(sync.id, "source")
      refute Global.diff?(source, synced)
    end

    test "it will reparent legacy services when present" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}]
      }, cluster, admin)

      global = insert(:global_service, reparent: true, service: source, distro: :eks, tags: [%{name: "sync", value: "test"}])
      sync = insert(:cluster, distro: :eks, tags: [%{name: "sync", value: "test"}])
      ignore1 = insert(:cluster, distro: :eks)
      ignore2 = insert(:cluster, distro: :k3s, tags: [%{name: "sync", value: "test"}])

      {:ok, legacy} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "wrong"},
        configuration: [%{name: "name", value: "value"}]
      }, sync, admin)

      :ok = Global.sync_clusters(global)

      refute Services.get_service_by_name(ignore1.id, "source")
      refute Services.get_service_by_name(ignore2.id, "source")

      synced = Services.get_service_by_name(sync.id, "source")
      assert synced.id == legacy.id
      assert synced.owner_id == global.id
      refute Global.diff?(source, synced)
    end

    test "it will sync too if provider is unspecified" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}]
      }, cluster, admin)

      global = insert(:global_service, service: source)
      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test"}])

      :ok = Global.sync_clusters(global)

      for cluster <- [sync, sync2, sync3] do
        synced = Services.get_service_by_name(cluster.id, "source")
        refute Global.diff?(source, synced)
      end
    end

    test "it will sync on tags if provider is unspecified but tags are" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)
      admin = admin_user()

      {:ok, source} = create_service(%{
        name: "source",
        namespace: "my-service",
        repository_id: git.id,
        git: %{ref: "main", folder: "k8s"},
        configuration: [%{name: "name", value: "value"}]
      }, cluster, admin)

      global = insert(:global_service, service: source, tags: [%{name: "sync", value: "test"}])
      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      :ok = Global.sync_clusters(global)

      synced = Services.get_service_by_name(sync.id, "source")
      refute Global.diff?(source, synced)
      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end
    end

    test "it can sync template global services" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)

      global = insert(:global_service,
        template: build(:service_template,
          repository_id: git.id,
          name: "source",
          namespace: "my-service",
          git: %{ref: "main", folder: "k8s"},
          configuration: [%{name: "name", value: "value"}],
          dependencies: [%{name: "cert-manager"}]
        ),
        cascade: %{delete: true},
        tags: [%{name: "sync", value: "test"}]
      )
      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source") |> Repo.preload([:dependencies])

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      refute svc.deleted_at

      %{dependencies: [dep]} = svc
      assert dep.name == "cert-manager"
      assert dep.status == :stale
      refute dep.template_id
      assert dep.service_id == svc.id
    end

    test "it can sync template global services with dynamic template overrides" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)

      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      another_sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      global = insert(:global_service,
        template: build(:service_template,
          repository_id: git.id,
          name: "source",
          namespace: "my-service",
          git: %{ref: "main", folder: ~s({{ context[cluster.handle].folder | default: "k8s" }})},
          configuration: [%{name: "name", value: "value"}]
        ),
        cascade: %{delete: true},
        context: build(:template_context, raw: %{sync.handle => %{"folder" => "k8s-special"}}),
        tags: [%{name: "sync", value: "test"}]
      )


      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s-special"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id

      svc2 = Services.get_service_by_name(another_sync.id, "source")

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "k8s"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s-special"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      refute svc.deleted_at
    end


    test "it can sync template helm global services with dynamic template overrides" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)

      sync = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      another_sync = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      global = insert(:global_service,
        template: build(:service_template,
          repository_id: git.id,
          name: "source",
          namespace: "my-service",
          git: %{ref: "main", folder: "helm"},
          helm: %{chart: "test", version: "{{ context[cluster.handle].version | default: '0.2.0' }}", url: "oci://my.helm.registry/charts"},
          configuration: [%{name: "name", value: "value"}]
        ),
        cascade: %{delete: true},
        context: build(:template_context, raw: %{sync.handle => %{"version" => "0.1.0"}}),
        tags: [%{name: "sync", value: "test"}]
      )


      :ok = Global.sync_clusters(refetch(global))

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "helm"
      assert svc.namespace == "my-service"
      assert svc.helm.chart == "test"
      assert svc.helm.version == "0.1.0"
      assert svc.helm.url == "oci://my.helm.registry/charts"
      assert svc.owner_id == global.id

      svc2 = Services.get_service_by_name(another_sync.id, "source")

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "helm"
      assert svc2.helm.chart == "test"
      assert svc2.helm.version == "0.2.0"
      assert svc2.helm.url == "oci://my.helm.registry/charts"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      :ok = Global.sync_clusters(refetch(global))

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "helm"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      assert svc.helm.chart == "test"
      assert svc.helm.version == "0.1.0"
      assert svc.helm.url == "oci://my.helm.registry/charts"
      refute svc.deleted_at
    end

    test "it can sync template global services with dynamic configuration blocks" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)

      sync = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      another_sync = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      {:ok, global} = Global.create(%{
        name: "source",
        template: %{
          repository_id: git.id,
          name: "source",
          namespace: "my-service",
          git: %{ref: "main", folder: "helm"},
          helm: %{chart: "test", version: "{{ context[cluster.handle].version | default: '0.2.0' }}", url: "oci://my.helm.registry/charts"},
          configuration: [%{name: "name", value: "{{ cluster.handle}}-hey!"}]
        },
        cascade: %{delete: true},
        context: %{raw: %{sync.handle => %{"version" => "0.1.0"}}},
        tags: [%{name: "sync", value: "test"}]
      }, nil, admin_user())

      :ok = Global.sync_clusters(refetch(global))

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "helm"
      assert svc.namespace == "my-service"
      assert svc.helm.chart == "test"
      assert svc.helm.version == "0.1.0"
      assert svc.helm.url == "oci://my.helm.registry/charts"
      assert svc.owner_id == global.id

      {:ok, %{"name" => val}} = Services.configuration(svc)
      assert val == "#{sync.handle}-hey!"

      svc2 = Services.get_service_by_name(another_sync.id, "source")

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "helm"
      assert svc2.helm.chart == "test"
      assert svc2.helm.version == "0.2.0"
      assert svc2.helm.url == "oci://my.helm.registry/charts"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id

      {:ok, %{"name" => val}} = Services.configuration(svc2)
      assert val == "#{another_sync.handle}-hey!"

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      # resyncs continue existing state
      :ok = Global.sync_clusters(refetch(global))

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.git.ref == "main"
      assert svc.git.folder == "helm"
      assert svc.namespace == "my-service"
      assert svc.helm.chart == "test"
      assert svc.helm.version == "0.1.0"
      assert svc.helm.url == "oci://my.helm.registry/charts"
      assert svc.owner_id == global.id

      {:ok, %{"name" => val}} = Services.configuration(svc)
      assert val == "#{sync.handle}-hey!"

      svc2 = Services.get_service_by_name(another_sync.id, "source")

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "helm"
      assert svc2.helm.chart == "test"
      assert svc2.helm.version == "0.2.0"
      assert svc2.helm.url == "oci://my.helm.registry/charts"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id

      {:ok, %{"name" => val}} = Services.configuration(svc2)
      assert val == "#{another_sync.handle}-hey!"

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end
    end

    test "it can sync template global services with dynamic configuration blocks and no repo" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)

      sync = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      another_sync = insert(:cluster, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      {:ok, global} = Global.create(%{
        name: "source",
        template: %{
          name: "source",
          namespace: "my-service",
          helm: %{chart: "test", version: "{{ context[cluster.handle].version | default: '0.2.0' }}", url: "oci://my.helm.registry/charts"},
          configuration: [%{name: "name", value: "{{ cluster.handle }}-hey!"}],
          sources: [
            %{
              git: %{ref: "main", folder: "{{ context[cluster.handle].version | default: 'helm' }}"},
              repository_id: git.id
            }
          ],
        },
        cascade: %{delete: true},
        context: %{raw: %{sync.handle => %{"version" => "0.1.0"}}},
        tags: [%{name: "sync", value: "test"}]
      }, nil, admin_user())

      :ok = Global.sync_clusters(refetch(global))

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.namespace == "my-service"
      assert svc.helm.chart == "test"
      assert svc.helm.version == "0.1.0"
      assert svc.helm.url == "oci://my.helm.registry/charts"
      assert svc.owner_id == global.id
      [source] = svc.sources
      assert source.git.ref == "main"
      assert source.git.folder == "0.1.0"
      assert source.repository_id == git.id

      {:ok, %{"name" => val}} = Services.configuration(svc)
      assert val == "#{sync.handle}-hey!"

      svc2 = Services.get_service_by_name(another_sync.id, "source")

      assert svc2.helm.chart == "test"
      assert svc2.helm.version == "0.2.0"
      assert svc2.helm.url == "oci://my.helm.registry/charts"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id
      [source] = svc2.sources
      assert source.git.ref == "main"
      assert source.git.folder == "helm"
      assert source.repository_id == git.id

      {:ok, %{"name" => val}} = Services.configuration(svc2)
      assert val == "#{another_sync.handle}-hey!"

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      # resyncs continue existing state
      :ok = Global.sync_clusters(refetch(global))

      svc = Services.get_service_by_name(sync.id, "source")

      assert svc.namespace == "my-service"
      assert svc.helm.chart == "test"
      assert svc.helm.version == "0.1.0"
      assert svc.helm.url == "oci://my.helm.registry/charts"
      assert svc.owner_id == global.id

      {:ok, %{"name" => val}} = Services.configuration(svc)
      assert val == "#{sync.handle}-hey!"

      svc2 = Services.get_service_by_name(another_sync.id, "source")

      assert svc2.helm.chart == "test"
      assert svc2.helm.version == "0.2.0"
      assert svc2.helm.url == "oci://my.helm.registry/charts"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id

      {:ok, %{"name" => val}} = Services.configuration(svc2)
      assert val == "#{another_sync.handle}-hey!"

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end
    end

    test "it can sync template global services with dynamic template overrides and contexts" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)

      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      another_sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])

      ctx1 = insert(:service_context, name: "ctx1")
      ctx2 = insert(:service_context, name: "ctx2")

      global = insert(:global_service,
        template: build(:service_template,
          repository_id: git.id,
          name: "source",
          contexts: [ctx1.name, ctx2.name],
          namespace: "my-service",
          git: %{ref: "main", folder: ~s({{ context[cluster.handle].folder | default: "k8s" }})},
          configuration: [%{name: "name", value: "value"}]
        ),
        cascade: %{delete: true},
        context: build(:template_context, raw: %{sync.handle => %{"folder" => "k8s-special"}}),
        tags: [%{name: "sync", value: "test"}]
      )

      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s-special"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      assert MapSet.new(svc.context_bindings, & &1.context_id)
             |> MapSet.equal?(MapSet.new([ctx1.id, ctx2.id]))

      svc2 = Services.get_service_by_name(another_sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "k8s"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id
      assert MapSet.new(svc2.context_bindings, & &1.context_id)
             |> MapSet.equal?(MapSet.new([ctx1.id, ctx2.id]))

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      :ok = Global.sync_clusters(global)

      # verify contexts are preserved

      svc = Services.get_service_by_name(sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s-special"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      refute svc.deleted_at
      assert MapSet.new(svc.context_bindings, & &1.context_id)
             |> MapSet.equal?(MapSet.new([ctx1.id, ctx2.id]))

      svc2 = Services.get_service_by_name(another_sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "k8s"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id
      assert MapSet.new(svc2.context_bindings, & &1.context_id)
             |> MapSet.equal?(MapSet.new([ctx1.id, ctx2.id]))
    end

    test "it can handle service contexts created after the global service" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      git = insert(:git_repository)
      cluster = insert(:cluster)

      sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      another_sync = insert(:cluster, provider: cluster.provider, tags: [%{name: "sync", value: "test"}])
      sync2 = insert(:cluster, provider: cluster.provider)
      sync3 = insert(:cluster, tags: [%{name: "sync", value: "test2"}])


      global = insert(:global_service,
        template: build(:service_template,
          repository_id: git.id,
          name: "source",
          contexts: ["{{ cluster.handle }}-ctx1", "{{ cluster.handle }}-ctx2"],
          namespace: "my-service",
          git: %{ref: "main", folder: ~s({{ context[cluster.handle].folder | default: "k8s" }})},
          configuration: [%{name: "name", value: "value"}]
        ),
        cascade: %{delete: true},
        context: build(:template_context, raw: %{sync.handle => %{"folder" => "k8s-special"}}),
        tags: [%{name: "sync", value: "test"}]
      )

      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s-special"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      assert svc.context_bindings == []

      svc2 = Services.get_service_by_name(another_sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "k8s"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id
      assert svc.context_bindings == []

      for cluster <- [sync2, sync3] do
        refute Services.get_service_by_name(cluster.id, "source")
      end

      ctx1 = insert(:service_context, name: "#{sync.handle}-ctx1")
      ctx2 = insert(:service_context, name: "#{sync.handle}-ctx2")

      ctx3 = insert(:service_context, name: "#{another_sync.handle}-ctx1")
      ctx4 = insert(:service_context, name: "#{another_sync.handle}-ctx2")

      :ok = Global.sync_clusters(global)

      svc = Services.get_service_by_name(sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc.git.ref == "main"
      assert svc.git.folder == "k8s-special"
      assert svc.namespace == "my-service"
      assert svc.owner_id == global.id
      assert MapSet.new(svc.context_bindings, & &1.context_id)
             |> MapSet.equal?(MapSet.new([ctx1.id, ctx2.id]))

      svc2 = Services.get_service_by_name(another_sync.id, "source") |> Console.Repo.preload(:context_bindings)

      assert svc2.git.ref == "main"
      assert svc2.git.folder == "k8s"
      assert svc2.namespace == "my-service"
      assert svc2.owner_id == global.id
      assert MapSet.new(svc2.context_bindings, & &1.context_id)
             |> MapSet.equal?(MapSet.new([ctx3.id, ctx4.id]))
    end
  end

  describe "#next_poll/1" do
    test "it can set the next poll at" do
      global = insert(:global_service, interval: "PT10M")

      {:ok, updated} = Global.next_poll(global)

      assert updated.next_poll_at
      assert updated.interval == "PT10M"
    end
  end
end
