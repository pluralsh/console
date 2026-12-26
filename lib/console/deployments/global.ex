defmodule Console.Deployments.Global do
  use Console.Services.Base
  import Console.Deployments.Policies
  import Console, only: [clean: 1]
  alias Console.PubSub
  alias Console.Deployments.{Services}
  alias Console.Services.Users
  alias Console.Schema.{
    GlobalService,
    Service,
    Cluster,
    User,
    Tag,
    ManagedNamespace,
    NamespaceInstance,
    ServiceTemplate,
    ServiceContext,
    ServiceDependency,
    Revision,
    TemplateContext
  }
  require Logger

  @type global_resp :: {:ok, GlobalService.t} | Console.error
  @type namespace_resp :: {:ok, ManagedNamespace.t} | Console.error

  def get!(id), do: Repo.get!(GlobalService, id)

  def get_by_name!(name), do: Repo.get_by!(GlobalService, name: name)

  def get_namespace!(id), do: Repo.get!(ManagedNamespace, id)

  def get_namespace_by_name!(name), do: Repo.get_by!(ManagedNamespace, name: name)

  def get_service(%GlobalService{} = svc, cluster_id), do: Services.get_service_by_name(cluster_id, svc_name(svc))

  def fetch_contexts([_ | _] = ctxs) do
    ServiceContext.for_names(ctxs)
    |> Repo.all()
  end
  def fetch_contexts(_), do: []

  # a template binds the contexts it names to every service it spawns (see `ServiceTemplate.load_contexts/1`), so naming
  # one needs read on it, like binding one to a service (see `Services.post_validate/3`).  Names it already had aren't
  # rechecked, so its other writers can still edit it
  defp validate_contexts(%ServiceTemplate{contexts: [_ | _] = names} = tpl, prev, %User{} = user) do
    (names -- prev)
    |> fetch_contexts()
    |> Enum.reduce_while({:ok, tpl}, fn ctx, acc ->
      case allow(ctx, scoped_to(user, "service.context", :read), :read) do
        {:ok, _} -> {:cont, acc}
        _ -> {:halt, {:error, "you cannot use service context #{ctx.name} without access to it"}}
      end
    end)
  end
  defp validate_contexts(tpl, _, _), do: {:ok, tpl}

  # write is checked again as saved, so a project can't be changed (or cleared, which targets every cluster) without write
  # where it ends up
  defp allow_moved(resource, %User{} = user) do
    case allow(resource, user, :write) do
      {:ok, _} = ok -> ok
      _ -> {:error, "you need write access to the project this is moved to"}
    end
  end

  defp template_contexts(%ServiceTemplate{contexts: [_ | _] = names}), do: names
  defp template_contexts(_), do: []

  # names rendered per cluster (see `dynamic_template/3`) couldn't be checked when the template was written, so they only
  # bind contexts of the global service's own project, unless the template also names the context literally.  A global
  # service without a project is left alone: writing one takes write on the deployment settings, which every project's
  # rbac falls back to, so its writers can read every context anyway
  defp scope_contexts(%ServiceTemplate{contexts: [_ | _] = rendered, inferred_contexts: [_ | _] = ids} = tpl, %ServiceTemplate{contexts: [_ | _] = raw}, %GlobalService{project_id: pid})
      when is_binary(pid) do
    refused =
      Enum.zip(raw, rendered)
      |> Enum.reject(fn {raw_name, name} -> raw_name == name end)
      |> Enum.map(&elem(&1, 1))
      |> Kernel.--(raw)
      |> fetch_contexts()
      |> Enum.filter(& &1.project_id != pid)
      |> MapSet.new(& &1.id)

    %{tpl | inferred_contexts: Enum.reject(ids, &MapSet.member?(refused, &1))}
  end
  defp scope_contexts(tpl, _, _), do: tpl

  def enqueue(%GlobalService{} = global) do
    global
    |> Ecto.Changeset.change(%{next_poll_at: Timex.now()})
    |> Repo.update()
  end

  @doc """
  Creates a new global service and defers syncing clusters through the pubsub broadcaster
  """
  @spec create(map, binary | nil, User.t) :: global_resp
  def create(attrs, service_id, %User{} = user) do
    start_transaction()
    |> add_operation(:global, fn _ ->
      %GlobalService{service_id: service_id}
      |> GlobalService.changeset(Map.put_new(attrs, :cascade, %{delete: true}))
      |> allow(user, :write)
      |> when_ok(:insert)
    end)
    |> add_operation(:source, fn %{global: global} -> validate_source(global, nil, user) end)
    |> add_operation(:contexts, fn %{global: global} -> validate_contexts(Repo.preload(global, [:template]).template, [], user) end)
    |> add_operation(:conflicts, fn %{global: global} -> check_conflicts(global) end)
    |> add_operation(:rev, fn %{global: global} ->
      Repo.preload(global, template: :dependencies)
      |> Map.get(:template)
      |> ensure_revision(get_in(attrs, [:template, :configuration]))
    end)
    |> execute(extract: :global)
    |> when_ok(&Repo.preload(&1, [template: :dependencies], force: true))
    |> notify(:create, user)
  end

  def create(attrs, %User{} = user), do: create(attrs, nil, user)

  # a global service copies its source service, configuration and secrets included, to every cluster it targets, so
  # cloning one needs the write access reading those takes
  defp validate_source(%GlobalService{service_id: id} = global, prev, user) when is_binary(id) and id != prev do
    case allow(Services.get_service!(id), scoped_to(user, :service, :write), :write) do
      {:ok, _} -> {:ok, global}
      _ -> {:error, "you need write access to a service to make it global"}
    end
  end
  defp validate_source(global, _, _), do: {:ok, global}

  @doc """
  Force syncs a global service to any target cluster
  """
  @spec sync(GlobalService.t, User.t) :: global_resp
  def sync(%GlobalService{} = global, %User{} = user) do
    with {:ok, global} <- allow(global, user, :write),
         :ok <- sync_clusters(global),
      do: {:ok, global}
  end


  @doc """
  Updates a global service by id
  """
  def update(attrs, id, %User{} = user) do
    start_transaction()
    |> add_operation(:fetch, fn _ ->
      get!(id)
      |> Repo.preload([:context, template: :dependencies])
      |> allow(user, :write)
    end)
    |> add_operation(:global, fn %{fetch: global} ->
      global
      |> GlobalService.changeset(attrs)
      |> Repo.update()
    end)
    |> add_operation(:moved, fn %{global: global} -> allow_moved(get!(global.id), user) end)
    |> add_operation(:source, fn %{global: global, fetch: prev} -> validate_source(global, prev.service_id, user) end)
    |> add_operation(:contexts, fn %{global: global, fetch: prev} ->
      validate_contexts(Repo.preload(global, [:template]).template, template_contexts(prev.template), user)
    end)
    |> add_operation(:conflicts, fn %{global: global} -> check_conflicts(global) end)
    |> add_operation(:rev, fn %{global: global} ->
      Repo.preload(global, template: :dependencies)
      |> Map.get(:template)
      |> ensure_revision(get_in(attrs, [:template, :configuration]))
    end)
    |> execute(extract: :global)
    |> when_ok(&Repo.preload(&1, [template: :dependencies], force: true))
    |> notify(:update, user)
  end

  @doc """
  Deletes a global service and delinks any created services
  """
  @spec delete(binary, User.t) :: global_resp
  def delete(global_id, %User{} = user) do
    start_transaction()
    |> add_operation(:global, fn _ ->
      get!(global_id)
      |> allow(user, :write)
    end)
    |> add_operation(:cascade, fn
      %{global: %GlobalService{cascade: %GlobalService.Cascade{detach: true}}} ->
        Service.for_owner(global_id)
        |> Repo.delete_all()
        |> ok()
      %{global: %GlobalService{cascade: %GlobalService.Cascade{delete: true}}} ->
        Service.for_owner(global_id)
        |> Repo.update_all(set: [deleted_at: Timex.now()])
        |> ok()
      %{global: _} ->
        Service.for_owner(global_id)
        |> Repo.update_all(set: [owner_id: nil])
        |> ok()
    end)
    |> add_operation(:delete, fn %{global: global} -> Repo.delete(global) end)
    |> execute(extract: :global)
    |> notify(:delete, user)
  end

  @doc """
  Creates a managed namespace instance and notifies along
  """
  @spec create_managed_namespace(map, User.t) :: namespace_resp
  def create_managed_namespace(attrs, %User{} = user) do
    start_transaction()
    |> add_operation(:ns, fn _ ->
      %ManagedNamespace{}
      |> ManagedNamespace.changeset(attrs)
      |> allow(user, :create)
      |> when_ok(:insert)
    end)
    |> add_operation(:contexts, fn %{ns: ns} -> validate_contexts(Repo.preload(ns, [:service]).service, [], user) end)
    |> add_operation(:rev, fn %{ns: ns} ->
      Repo.preload(ns, [service: :dependencies])
      |> Map.get(:service)
      |> ensure_revision(get_in(attrs, [:service, :configuration]))
    end)
    |> execute(extract: :ns)
    |> when_ok(&Repo.preload(&1, [service: :dependencies], force: true))
    |> notify(:create, user)
  end

  @doc """
  Updates a managed namespace instance
  """
  @spec update_managed_namespace(map, binary, User.t) :: namespace_resp
  def update_managed_namespace(attrs, namespace_id, %User{} = user) do
    start_transaction()
    |> add_operation(:fetch, fn _ ->
      get_namespace!(namespace_id)
      |> Repo.preload([service: :dependencies])
      |> allow(user, :write)
    end)
    |> add_operation(:ns, fn %{fetch: ns} ->
      ManagedNamespace.changeset(ns, attrs)
      |> Repo.update()
    end)
    |> add_operation(:moved, fn %{ns: ns} -> allow_moved(get_namespace!(ns.id), user) end)
    |> add_operation(:contexts, fn %{ns: ns, fetch: prev} ->
      validate_contexts(Repo.preload(ns, [:service]).service, template_contexts(prev.service), user)
    end)
    |> add_operation(:rev, fn %{ns: ns} ->
      Repo.preload(ns, [service: :dependencies])
      |> Map.get(:service)
      |> ensure_revision(get_in(attrs, [:service, :configuration]))
    end)
    |> execute(extract: :ns)
    |> when_ok(&Repo.preload(&1, [service: :dependencies], force: true))
    |> notify(:update, user)
  end

  @doc """
  Soft-Deletes a managed namespace instance and schedules full deletion for when all instances have
  been deleted
  """
  @spec delete_managed_namespace(binary, User.t) :: namespace_resp
  def delete_managed_namespace(namespace_id, %User{} = user) do
    get_namespace!(namespace_id)
    |> Ecto.Changeset.change(%{deleted_at: Timex.now()})
    |> allow(user, :delete)
    |> when_ok(:update)
    |> notify(:delete, user)
  end

  @doc """
  Determines if a global service is eligible for this cluster
  """
  @spec match?(GlobalService.t | ManagedNamespace.t, Cluster.t) :: boolean
  def match?(%GlobalService{} = global, %Cluster{} = cluster) do
    Enum.all?([
      {:field, global.distro, cluster.distro},
      {:field, global.provider_id, cluster.provider_id},
      {:field, global.project_id, cluster.project_id},
      {:tags, global.tags, cluster.tags},
      {:mgmt, global.mgmt, cluster.self},
    ], &matcher/1)
  end

  def match?(%ManagedNamespace{target: nil}, _), do: true
  def match?(%ManagedNamespace{target: %{} = target} = mn, %Cluster{} = cluster) do
    Enum.all?([
      {:field, target.distro, cluster.distro},
      {:tags, target.tags, cluster.tags},
      {:field, mn.project_id, cluster.project_id},
    ], &matcher/1)
  end

  defp matcher({:field, nil, _}), do: true
  defp matcher({:field, v, v}), do: true
  defp matcher({:field, _, _}), do: false
  defp matcher({:mgmt, false, true}), do: false
  defp matcher({:mgmt, _, _}), do: true
  defp matcher({:tags, %{} = tags, t2}) do
    Enum.map(tags, fn {k, v} -> %{name: k,  value: v} end)
    |> matches_tags?(t2)
  end
  defp matcher({:tags, t1, t2}), do: matches_tags?(t1, t2)

  @doc """
  Clones the global service directly into the target cluster
  """
  @spec add_to_cluster(GlobalService.t, Cluster.t) :: Services.service_resp
  def add_to_cluster(global, cluster), do: add_to_cluster(global, cluster, bot())

  @spec add_to_cluster(GlobalService.t, Cluster.t, User.t) :: Services.service_resp
  def add_to_cluster(%GlobalService{} = global, %Cluster{id: cid} = cluster, user) do
    global = Repo.preload(global, [:context])
    global = load_configuration(global)
    case {global, cluster.gs_instance || Services.get_service_by_name(cid, svc_name(global))} do
      {%GlobalService{id: id}, %Service{owner_id: id} = svc} -> sync_service(global, svc, user)
      {%GlobalService{reparent: true}, %Service{} = svc} -> sync_service(global, svc, user)
      {%GlobalService{id: gid, template: %ServiceTemplate{} = tpl}, nil} ->
        tpl
        |> dynamic_template(cluster, global)
        |> ServiceTemplate.load_contexts()
        |> scope_contexts(tpl, global)
        |> ServiceTemplate.attributes()
        |> Map.put(:owner_id, gid)
        |> Map.put(:dependencies, svc_deps(tpl.dependencies, []))
        |> Services.create_service(cid, user)
      {%GlobalService{id: gid, service_id: sid}, nil} when is_binary(sid) ->
        Services.clone_service(%{owner_id: gid}, sid, cid, user)
      {_, svc} -> {:error, {:already_exists, svc}}
    end
  end

  @doc """
  it can resync a service owned by a global service
  """
  @spec sync_service(GlobalService.t | Service.t, Service.t, User.t) :: Services.service_resp | :ok
  def sync_service(%GlobalService{template: %ServiceTemplate{} = tpl, id: id} = global, %Service{} = dest, %User{} = user) do
    Logger.info "Attempting to resync service #{dest.id}"
    global = Repo.preload(global, [:context])
    dest   = Repo.preload(dest, [:context_bindings, :dependencies, :cluster])
    tpl    = Repo.preload(tpl, [:dependencies])
    tpl    = dynamic_template(tpl, dest.cluster, global)
             |> ServiceTemplate.load_contexts()
             |> scope_contexts(tpl, global)
    case diff?(tpl, dest) do
      true -> ServiceTemplate.attributes(tpl)
              |> Map.put(:dependencies, svc_deps(tpl.dependencies, dest.dependencies))
              |> Map.put(:owner_id, id)
              |> Services.update_service(dest.id, user)
      false ->
        Logger.debug "did not update service due to no differences"
        dest
    end
  end

  def sync_service(%GlobalService{service: %Service{} = source, id: id}, %Service{} = dest, %User{} = user),
    do: sync_service(source, %{dest | owner_id: id}, user)

  def sync_service(%Service{} = source, %Service{owner_id: owner_id} = dest, %User{} = user) do
    Logger.info "attempting to resync service #{dest.id}"
    source = Repo.preload(source, [:context_bindings, :dependencies])
    dest = Repo.preload(dest, [:context_bindings, :dependencies])
    with {:ok, source_secrets} <- Services.configuration(source),
         {:ok, dest_secrets} <- Services.configuration(dest),
         {:diff, true} <- {:diff, diff?(source, dest, source_secrets, dest_secrets)} do
      Services.update_service(%{
        templated: source.templated,
        namespace: source.namespace,
        owner_id: owner_id,
        configuration: Enum.map(Map.merge(dest_secrets, source_secrets), fn {k, v} -> %{name: k, value: v} end),
        repository_id: source.repository_id,
        protect: source.protect,
        sync_config: clean(source.sync_config),
        git: clean(source.git),
        helm: clean(source.helm),
        kustomize: clean(source.kustomize),
        dependencies: svc_deps(source.dependencies, dest.dependencies)
      }, dest.id, user)
    else
      err ->
        Logger.debug "did not sync service due to: #{inspect(err)}"
        dest
    end
  end

  def next_poll(%GlobalService{} = global) do
    global
    |> GlobalService.next_poll_changeset(global.interval)
    |> Repo.update()
  end

  @doc """
  Adds the given global service to all target clusters
  """
  @spec sync_clusters(GlobalService.t) :: :ok
  def sync_clusters(%GlobalService{id: gid} = global) do
    %{service: svc} = global = Repo.preload(global, [:context, template: :dependencies, service: [:context_bindings, :dependencies]])
    global = load_configuration(global)
    bot = bot()

    service_ids = GlobalService.service_ids(gid)
                  |> Repo.all()
                  |> MapSet.new()

    Cluster.ignore_ids(if not is_nil(svc), do: [svc.cluster_id], else: [])
    |> Cluster.target(global)
    |> Cluster.stream()
    |> Repo.stream(method: :keyset)
    |> Console.throttle(count: 100, pause: 100)
    |> Stream.chunk_every(100)
    |> Stream.flat_map(&add_gs_instances(global, &1))
    |> Task.async_stream(&add_to_cluster(global, &1, bot), max_concurrency: 4)
    |> Stream.map(fn
      {:ok, res} -> res
      _ -> nil
    end)
    |> Stream.map(fn
      {:ok, %Service{id: id}} -> id
      %Service{id: id} -> id
      {:error, {:already_exists, %Service{id: id}}} -> id
      err ->
        Logger.error "Error global service to cluster #{inspect(err)}"
        nil
    end)
    |> Stream.filter(& &1)
    |> MapSet.new()
    |> (fn s -> MapSet.difference(service_ids, s) end).()
    |> MapSet.to_list()
    |> maybe_drain(global)
    :ok
  end

  defp add_gs_instances(%GlobalService{id: gid}, clusters) when is_list(clusters) do
    Enum.map(clusters, & &1.id)
    |> Service.for_clusters()
    |> Service.for_owner(gid)
    |> Service.preloaded([:context_bindings, :dependencies, :cluster])
    |> Repo.all()
    |> Map.new(& {&1.cluster_id, &1})
    |> then(& Enum.map(clusters, fn %Cluster{} = cluster -> %Cluster{cluster | gs_instance: &1[cluster.id]} end))
  end

  @doc """
  Determines if a given list of service ids should be drained due to a state event
  """
  @spec maybe_drain([Service.t]) :: :ok
  def maybe_drain(service_ids) do
    Logger.info "Attempting to drain [#{Enum.join(service_ids, ", ")}]"
    bot = bot()

    batched(service_ids, fn service_ids ->
      Service.for_ids(service_ids)
      |> Repo.all()
      |> Repo.preload([:owner])
      |> Enum.each(fn
        %{owner: %GlobalService{cascade: %{delete: true}}} = svc ->
          Services.delete_service(svc.id, bot)
        %{owner: %GlobalService{cascade: %{detach: true}}} = svc ->
          Services.detach_service(svc.id, bot)
        _ -> :ok
      end)
    end)
  end


  @doc """
  Ensures a managed namespace is synchronized across all target clusters
  """
  def reconcile_namespace(%ManagedNamespace{} = ns) do
    ns = Repo.preload(ns, [:clusters, service: :dependencies])
         |> load_configuration()
    bot = bot()

    Cluster.target(ns.target || %{})
    |> Cluster.or_ids(Enum.map(ns.clusters, & &1.id))
    |> Cluster.stream()
    |> Repo.stream(method: :keyset)
    |> Stream.each(&sync_namespace(&1, ns, bot))
    |> Stream.run()
  end

  @doc """
  Ensures the service associated with the given managed namespace has been properly synchronized
  """
  @spec sync_namespace(Cluster.t, ManagedNamespace.t) :: Services.service_resp | :ok
  def sync_namespace(%Cluster{} = cluster, %ManagedNamespace{} = ns, user \\ nil) do
    user = user || bot()
    with %NamespaceInstance{} = ni <- Repo.get_by(NamespaceInstance, cluster_id: cluster.id, namespace_id: ns.id),
         %{service: %Service{} = service} <- Repo.preload(ni, [service: [:context_bindings, :dependencies]]),
         {:diff, true} <- {:diff, diff?(%{ns.service | ignore_sync: true}, service)} do
      namespace_service_attrs(ns, service.dependencies)
      |> Map.delete(:name)
      |> Services.update_service(service.id, user)
    else
      nil -> create_namespace_instance(ns, cluster, user)
      {:diff, _} -> Logger.info "No differences found for namespace #{ns.name}[#{ns.id}] on cluster #{cluster.handle}"
    end
  end

  defp create_namespace_instance(%ManagedNamespace{service: %{}} = ns, %Cluster{id: cid} = cluster, %User{} = user) do
    %{name: name} = attrs = namespace_service_attrs(ns, [])
    start_transaction()
    |> add_operation(:service, fn _ ->
      case Services.get_service_by_name(cid, name) do
        %Service{} = svc -> {:ok, svc}
        _ -> Services.create_service(attrs, cid, user)
      end
    end)
    |> add_operation(:instance, fn %{service: svc} ->
      case Repo.get_by(NamespaceInstance, cluster_id: cid, service_id: svc.id) do
        %NamespaceInstance{} = ni -> ni
        _ -> %NamespaceInstance{}
      end
      |> NamespaceInstance.changeset(%{
        service_id: svc.id,
        cluster_id: cluster.id,
        namespace_id: ns.id
      })
      |> Repo.insert_or_update()
    end)
    |> execute(extract: :service)
  end
  defp create_namespace_instance(ns, _, _), do: Logger.info "Namespace #{ns.name}[#{ns.id}] does not specify a service"

  defp namespace_service_attrs(%ManagedNamespace{service: %{} = tpl} = ns, deps) do
    ServiceTemplate.attributes(tpl, namespace_name(ns), "#{ns.name}-core")
    |> Map.put(:dependencies, svc_deps(tpl.dependencies, deps))
    |> Map.put(:sync_config, %{create_namespace: false})
  end

  def namespace_name(%ManagedNamespace{namespace: n}) when is_binary(n), do: n
  def namespace_name(%ManagedNamespace{name: n}), do: n

  @doc """
  Will either hard delete a managed namespace with no remaining instances or begin deleting its
  associated services
  """
  def drain_managed_namespace(%ManagedNamespace{id: id, deleted_at: d} = ns) when not is_nil(d) do
    NamespaceInstance.for_namespace(id)
    |> Repo.exists?()
    |> case do
      true -> do_drain(ns)
      false -> Repo.delete(ns)
    end
  end
  def drain_managed_namespace(_), do: :ok

  defp do_drain(%ManagedNamespace{id: id}) do
    bot = bot()
    NamespaceInstance.for_namespace(id)
    |> NamespaceInstance.undeleted()
    |> NamespaceInstance.stream()
    |> Repo.stream(method: :keyset)
    |> Stream.each(&Services.delete_service(&1.service_id, bot))
    |> Stream.run()
  end

  @doc """
  Syncs all global services and managed namespaces attached to a cluster
  """
  @spec sync_cluster(Cluster.t) :: :ok
  def sync_cluster(%Cluster{} = cluster) do
    cluster = Repo.preload(cluster, [:tags])
    bot = %{Users.get_bot!("console") | roles: %{admin: true}}
    svcs =  Service.globalized()
            |> Service.for_cluster(cluster.id)
            |> Repo.all()
            |> MapSet.new(& &1.id)

    GlobalService.stream()
    |> GlobalService.preloaded()
    |> Repo.stream(method: :keyset)
    |> Stream.filter(&__MODULE__.match?(&1, cluster))
    |> Stream.map(fn global ->
      case add_to_cluster(global, cluster) do
        {:ok, %Service{id: id}} -> id
        %Service{id: id} -> id
        {:error, {:already_exists, %Service{id: id}}} -> id
        _ -> nil
      end
    end)
    |> Stream.filter(& &1)
    |> Enum.into(MapSet.new())
    |> (fn expected -> MapSet.difference(svcs, expected) end).()
    |> MapSet.to_list()
    |> maybe_drain()

    ManagedNamespace.for_cluster(cluster)
    |> ManagedNamespace.preloaded()
    |> ManagedNamespace.stream()
    |> Repo.stream(method: :keyset)
    |> Stream.each(&sync_namespace(cluster, &1, bot))
    |> Stream.run()
  end

  @spec maybe_drain([binary], GlobalService.t) :: :ok
  def maybe_drain(service_ids, %GlobalService{cascade: %{delete: true}}) do
    batched(service_ids, fn ids ->
      Service.for_ids(ids)
      |> Repo.update_all(set: [deleted_at: Timex.now()])
    end)
    :ok
  end

  def maybe_drain(service_ids, %GlobalService{cascade: %{detach: true}}) do
    batched(service_ids, fn ids ->
      Service.for_ids(ids)
      |> Repo.delete_all()
    end)
    :ok
  end

  def maybe_drain(_, _), do: :ok

  defp batched(ids, operation) do
    Stream.chunk_every(ids, 500)
    |> Enum.each(operation)
  end

  defp check_conflicts(%GlobalService{} = global) do
    Service.conflicting(global)
    |> Repo.exists?()
    |> case do
      true -> {:error, "A global service managed service with the same name already exists on one or more clusters"}
      false -> {:ok, global}
    end
  end

  defp svc_name(%GlobalService{template: %ServiceTemplate{name: name}}), do: name
  defp svc_name(%GlobalService{service: %Service{name: name}}), do: name
  defp svc_name(%GlobalService{name: name}), do: name

  defp bot(), do: %{Users.get_bot!("console") | roles: %{admin: true}}

  @doc """
  Fetches associated secure configuration of a service template
  """
  @spec configuration(ServiceTemplate.t) :: {:ok, map} | Console.error
  def configuration(%ServiceTemplate{configuration: config}) when is_list(config) do
    {:ok, Map.new(config, fn %{name: n, value: v} -> {n, v} end)}
  end

  def configuration(%ServiceTemplate{revision_id: id}) when is_binary(id),
    do: secret_store().fetch(id)

  def configuration(_), do: {:ok, %{}}

  def load_configuration(%GlobalService{template: %ServiceTemplate{} = tpl} = global) do
    tpl = ServiceTemplate.load_configuration(tpl)
    tpl = ServiceTemplate.load_contexts(tpl)
    put_in(global.template, tpl)
  end

  def load_configuration(%ManagedNamespace{service: %ServiceTemplate{} = tpl} = ns) do
    tpl = ServiceTemplate.load_configuration(tpl)
    tpl = ServiceTemplate.load_contexts(tpl)
    put_in(ns.service, tpl)
  end

  def load_configuration(pass), do: pass

  @doc """
  Determines if services are different enough to merit resyncing
  """
  @spec diff?(Service.t | ManagedNamespace.t | ServiceTemplate.t, Service.t) :: boolean | {:error, term}
  def diff?(%ManagedNamespace{service: %ServiceTemplate{} = template}, %Service{} = dest),
    do: diff?(template, dest)

  def diff?(%ServiceTemplate{} = spec, %Service{} = dest) do
    spec = Repo.preload(spec, [:dependencies])
    dest = Repo.preload(dest, [:dependencies])
    with {:ok, source_secrets} <- configuration(spec),
         {:ok, dest_secrets} <- Services.configuration(dest),
      do: (fields_different?(spec, dest) || specs_different?(spec, dest) ||
            !contexts_equal?(spec, dest) || !deps_equal?(spec, dest) ||
            missing_source?(source_secrets, dest_secrets))
  end

  def diff?(%Service{} = source, %Service{} = dest) do
    source = Repo.preload(source, [:dependencies])
    dest   = Repo.preload(dest, [:dependencies])
    with {:ok, source_secrets} <- Services.configuration(source),
         {:ok, dest_secrets} <- Services.configuration(dest),
      do: diff?(source, dest, source_secrets, dest_secrets)
  end

  def diff?(_, _), do: false

  defp diff?(%Service{} = s, %Service{} = d, source, dest) do
    (missing_source?(source, dest) || !deps_equal?(s, d) ||
      specs_different?(s, d) || fields_different?(s, d))
  end

  defp ensure_revision(%ServiceTemplate{} = template, config) do
    start_transaction()
    |> add_operation(:revision, fn _ ->
      case Repo.preload(template, [:revision]) do
        %ServiceTemplate{revision: %Revision{} = rev} -> {:ok, rev}
        _ -> Repo.insert(%Revision{template_id: template.id, version: "0.1.0"})
      end
    end)
    |> add_operation(:update, fn %{revision: %{id: id}} ->
      ServiceTemplate.changeset(template, %{revision_id: id})
      |> Repo.update()
    end)
    |> add_operation(:secrets, fn %{revision: %{id: id}} ->
      secrets = Enum.into(config || [], %{}, & {&1.name, &1.value})
      secret_store().store(id, secrets)
    end)
    |> execute(extract: :update)
  end
  defp ensure_revision(nil, _), do: {:ok, %{}}

  defp secret_store(), do: Console.conf(:secret_store)

  defp matches_tags?([], _), do: true
  defp matches_tags?(tags, other_tags) do
    dest = Tag.as_map(other_tags)
    Tag.as_map(tags)
    |> Enum.all?(fn {k, v} -> dest[k] == v end)
  end

  defp missing_source?(source, dest) do
    Enum.any?(source, fn {k, v} -> dest[k] != v end)
  end

  defp contexts_equal?(%ServiceTemplate{inferred_contexts: ctxs}, svc) do
    MapSet.new(svc.context_bindings || [], & &1.context_id)
    |> MapSet.equal?(MapSet.new(ctxs || []))
  end

  defp deps_equal?(%{dependencies: deps}, svc) do
    MapSet.new(svc.dependencies || [], & &1.name)
    |> MapSet.equal?(MapSet.new(deps || [], & &1.name))
  end

  defp fields_different?(svc1, svc2) do
    Enum.any?(~w(repository_id namespace templated protect)a, & Map.get(svc1, &1) != Map.get(svc2, &1))
  end

  @spec svc_deps([ServiceDependency.t], [ServiceDependency.t]) :: [map]
  defp svc_deps(dependencies, existing) do
    existing_by_name = Map.new(existing, & {&1.name, &1})
    Enum.map(dependencies, fn dep ->
      case Map.get(existing_by_name, dep.name) do
        %ServiceDependency{id: id, name: n, status: s} ->
          %{name: n, id: id, status: s}
        _ -> %{name: dep.name}
      end
    end)
  end

  defp specs_different?(source, dest) do
    Enum.any?(spec_fields(source), fn key ->
      s = Map.get(source, key)
      d = Map.get(dest, key)
      clean(s) != clean(d)
    end)
  end

  defp spec_fields(%{ignore_sync: true}), do: ~w(helm sources renderers git kustomize)a
  defp spec_fields(_), do: ~w(helm renderers sources git kustomize sync_config)a

  defp dynamic_template(attrs, %Cluster{} = cluster, %GlobalService{context: %TemplateContext{raw: %{} = ctx}}) do
    template_fields(attrs, [
      ~w(helm version)a,
      ~w(helm chart)a,
      ~w(helm values_files)a,
      ~w(contexts)a,
      ~w(configuration)a,
      ~w(lua_script)a,
      ~w(git ref)a,
      ~w(git folder)a
    ], cluster, ctx)
    |> add_sources(cluster, ctx)
  end
  defp dynamic_template(attrs, _, _), do: attrs

  defp add_sources(%{sources: [_ | _] = sources} = attrs, cluster, ctx) do
    source = Enum.map(sources, fn source ->
      fields = [~w(git ref)a, ~w(git folder)a]
      template_fields(source, fields, cluster, ctx)
    end)
    Map.put(attrs, :sources, source)
  end
  defp add_sources(attrs, _, _), do: attrs

  defp template_fields(attrs, fields, cluster, ctx) do
    Enum.map(fields, fn keys -> Enum.map(keys, &Access.key/1) end)
    |> Enum.reduce(attrs, fn path, acc ->
      case get_in(attrs, path) do
        str when is_binary(str) ->
          put_in(acc, path, render_solid_raw(str, cluster, ctx))
        [%{value: v} | _] = vals when is_binary(v) ->
          put_in(acc, path, Enum.map(vals, fn %{name: n, value: v} -> %{name: n, value: render_solid_raw(v, cluster, ctx)} end))
        [v | _] = vals when is_binary(v) ->
          put_in(acc, path, Enum.map(vals, &render_solid_raw(&1, cluster, ctx)))
        _ -> acc
      end
    end)
  end

  @solid_opts [strict_variables: false, strict_filters: true]

  def render_solid_raw(template, %Cluster{} = cluster, ctx) do
    with {:ok, tpl} <- Solid.parse(template),
         {:ok, res, _} <- Solid.render(tpl, %{"context" => ctx, "cluster" => cluster}, @solid_opts) do
      IO.iodata_to_binary(res)
    else
      err ->
        Logger.error("Error rendering template: #{inspect(err)}")
        template
    end
  end

  def notify({:ok, %GlobalService{} = svc}, :create, user),
    do: handle_notify(PubSub.GlobalServiceCreated, svc, actor: user)
  def notify({:ok, %GlobalService{} = svc}, :update, user),
    do: handle_notify(PubSub.GlobalServiceUpdated, svc, actor: user)
  def notify({:ok, %GlobalService{} = svc}, :delete, user),
    do: handle_notify(PubSub.GlobalServiceDeleted, svc, actor: user)

  def notify({:ok, %ManagedNamespace{} = svc}, :create, user),
    do: handle_notify(PubSub.ManagedNamespaceCreated, svc, actor: user)
  def notify({:ok, %ManagedNamespace{} = svc}, :update, user),
    do: handle_notify(PubSub.ManagedNamespaceUpdated, svc, actor: user)
  def notify({:ok, %ManagedNamespace{} = svc}, :delete, user),
    do: handle_notify(PubSub.ManagedNamespaceDeleted, svc, actor: user)

  def notify(pass, _, _), do: pass
end
