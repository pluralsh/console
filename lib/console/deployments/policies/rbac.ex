defmodule Console.Deployments.Policies.Rbac do
  alias Console.Repo
  alias Console.Deployments.Settings
  alias Console.Schema.{
    Group,
    Cluster,
    ClusterProvider,
    Service,
    DeploymentSettings,
    GitRepository,
    HelmRepository,
    User,
    GlobalService,
    ProviderCredential,
    Pipeline,
    PipelineGate,
    PipelineContext,
    AgentMigration,
    RuntimeService,
    ManagedNamespace,
    PrAutomation,
    PolicyConstraint,
    PinnedCustomResource,
    Stack,
    StackRun,
    CustomStackRun,
    RunStep,
    Project,
    User,
    SharedSecret,
    Observer,
    Catalog,
    ClusterInsightComponent,
    VulnerabilityReport,
    ClusterRegistration,
    ClusterISOImage,
    Flow,
    McpServer,
    OIDCProvider,
    PreviewEnvironmentTemplate,
    ComplianceReportGenerator,
    TemporaryCredential,
    ServiceContext,
    CloudConnection,
    Sentinel,
    SentinelRun,
    SentinelRunJob,
    AgentRuntime,
    AgentRun,
    ClusterUpgrade,
    ClusterUpgradeStep,
    Workbench,
    WorkbenchJob,
    WorkbenchJobActivity,
    WorkbenchTool,
    WorkbenchPolicy,
    BindingPolicy,
    StackPolicy,
    WorkbenchCron,
    WorkbenchPrompt,
    QueuedPrompt,
    WorkbenchSkill,
    WorkbenchKnowledge,
    WorkbenchEval,
    WorkbenchEvalResult,
    WorkbenchWebhook,
    WorkbenchChatbot,
    WorkbenchDevbox,
    Devbox,
    DevboxInstance,
    DevboxInstanceSession,
    DevboxInstanceInteraction,
    DevboxSnapshot,
    IssueWebhook,
    ObservabilityWebhook,
    Monitor,
    Dashboard,
    ChatConnection,
    Policy,
    ChatbotMessage
  }

  def globally_readable(query, %User{roles: %{admin: true}}, _), do: query
  def globally_readable(query, %User{} = user, fallback) when is_function(fallback) do
    global_access(query, user, :read, fallback)
  end

  @doc """
  Same as `globally_readable/3`, but only users who can write the global settings skip the query.
  Global read access stays on the fallback.
  """
  def globally_writable(query, %User{roles: %{admin: true}}, _), do: query
  def globally_writable(query, %User{} = user, fallback) when is_function(fallback) do
    global_access(query, user, :write, fallback)
  end

  defp global_access(query, user, action, fallback) do
    user = Console.Services.Rbac.preload(user)

    Settings.fetch()
    |> evaluate(user, action)
    |> case do
      true -> query
      _ -> fallback.(query, user.id, Enum.map(Group.live(user.groups), & &1.id))
    end
  end

  def rbac(resource, user, action, err \\ "forbidden") do
    case evaluate(resource, user, action) do
      true -> :pass
      false -> {:error, err}
    end
  end

  def evaluate(%PipelineContext{} = ctx, %User{} = user, action),
    do: recurse(ctx, user, action, & &1.pipeline)
  def evaluate(%PipelineGate{} = gate, %User{} = user, action),
    do: recurse(gate, user, action, & &1.edge.pipeline)
  def evaluate(%OIDCProvider{} = oidc, %User{} = user, action),
    do: recurse(oidc, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%Project{} = pipe, %User{} = user, action),
    do: recurse(pipe, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%IssueWebhook{} = webhook, %User{} = user, action),
    do: recurse(webhook, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%ChatConnection{} = conn, %User{} = user, action),
    do: recurse(conn, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%ObservabilityWebhook{} = webhook, %User{} = user, action),
    do: recurse(webhook, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%Pipeline{} = pipe, %User{} = user, action),
    do: recurse(pipe, user, action, & [&1.project, &1.flow])
  def evaluate(%Service{} = svc, %User{} = user, action),
    do: recurse(svc, user, action, & [&1.cluster, &1.flow])
  def evaluate(%RuntimeService{} = svc, %User{} = user, action),
    do: recurse(svc, user, action, & &1.cluster)
  def evaluate(%AgentMigration{}, %User{} = user, action),
    do: recurse(Settings.fetch(), user, action)
  def evaluate(%Cluster{} = cluster, %User{} = user, action),
    do: recurse(cluster, user, action, & &1.project)
  def evaluate(%ClusterProvider{} = cluster, %User{} = user, action),
    do: recurse(cluster, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%ProviderCredential{} = cred, %User{} = user, action),
    do: recurse(cred, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%PrAutomation{} = pr, %User{} = user, action),
    do: recurse(pr, user, action, & [&1.project, &1.catalog])
  def evaluate(%Observer{} = obs, %User{} = user, action),
    do: recurse(obs, user, action, & &1.project)
  def evaluate(%GitRepository{}, %User{} = user, action),
    do: recurse(Settings.fetch(), user, action)
  def evaluate(%HelmRepository{}, %User{} = user, action),
    do: recurse(Settings.fetch(), user, action)
  def evaluate(%ClusterInsightComponent{} = comp, user, action),
    do: recurse(comp, user, action, & &1.cluster)
  def evaluate(%VulnerabilityReport{} = comp, user, action),
    do: recurse(comp, user, action, & &1.cluster)
  def evaluate(%ClusterRegistration{} = reg, user, action),
    do: recurse(reg, user, action, & &1.project)
  def evaluate(%ClusterISOImage{} = reg, user, action),
    do: recurse(reg, user, action, & &1.project)
  def evaluate(%Flow{} = flow, user, action),
    do: recurse(flow, user, action, & &1.project)
  def evaluate(%McpServer{} = mcp, user, action),
    do: recurse(mcp, user, action, & &1.project)
  # requesters and approvers can read a temporary credential, only admins (who pass every policy) can write one, and
  # global settings bindings don't make anyone a requester or approver
  def evaluate(%TemporaryCredential{} = cred, user, :read),
    do: evaluate(cred, user, :request) || evaluate(cred, user, :approve)
  # nor does an elevation, whose jit group never counts toward requesting or approving one
  def evaluate(%TemporaryCredential{} = cred, %User{groups: [_ | _] = groups} = user, action) when action in [:request, :approve],
    do: recurse(cred, %{user | groups: Enum.reject(groups, & &1.jit)}, action)
  def evaluate(%TemporaryCredential{} = cred, user, action) when action in [:request, :approve],
    do: recurse(cred, user, action)
  def evaluate(%TemporaryCredential{}, _, _), do: false
  def evaluate(%ComplianceReportGenerator{} = gen, user, action),
    do: recurse(gen, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%ServiceContext{} = ctx, user, action),
    do: recurse(ctx, user, action, & &1.project)
  def evaluate(%Sentinel{} = sentinel, user, action),
    do: recurse(sentinel, user, action, & &1.project)
  def evaluate(%SentinelRun{} = run, user, action),
    do: recurse(run, user, action, & &1.sentinel)
  def evaluate(%SentinelRunJob{} = job, user, action),
    do: recurse(job, user, action, & &1.sentinel_run)
  def evaluate(%ClusterUpgrade{} = upgrade, %User{} = user, action),
    do: recurse(upgrade, user, action, & &1.cluster)
  def evaluate(%ClusterUpgradeStep{} = step, %User{} = user, action),
    do: recurse(step, user, action, & &1.upgrade)
  def evaluate(%Workbench{} = workbench, user, action),
    do: recurse(workbench, user, action, & &1.project)
  def evaluate(%WorkbenchPolicy{} = policy, user, action),
    do: recurse(policy, user, action, & &1.workbench)
  def evaluate(%BindingPolicy{} = policy, user, action),
    do: recurse_all(policy, user, action, & [&1.policy, &1.bind_policy])
  def evaluate(%StackPolicy{} = policy, user, action),
    do: recurse(policy, user, action, & &1.stack)
  def evaluate(%Policy{} = policy, user, action),
    do: recurse(policy, user, action, & &1.project)
  def evaluate(%WorkbenchTool{} = tool, user, action),
    do: recurse(tool, user, action, & &1.project)
  def evaluate(%WorkbenchJob{} = job, user, action),
    do: recurse(job, user, action, & &1.workbench)
  def evaluate(%ChatbotMessage{} = msg, user, action),
    do: recurse(msg, user, action, & &1.workbench_job)
  def evaluate(%WorkbenchJobActivity{} = activity, user, action),
    do: recurse(activity, user, action, & &1.workbench_job)
  def evaluate(%WorkbenchCron{} = cron, user, action),
    do: recurse(cron, user, action, & &1.workbench)
  def evaluate(%WorkbenchPrompt{} = prompt, user, action),
    do: recurse(prompt, user, action, & &1.workbench)
  def evaluate(%QueuedPrompt{} = prompt, user, action),
    do: recurse(prompt, user, action, & &1.workbench_job)
  def evaluate(%WorkbenchSkill{} = skill, user, action),
    do: recurse(skill, user, action, & &1.workbench)
  def evaluate(%WorkbenchKnowledge{} = knowledge, user, action),
    do: recurse(knowledge, user, action, & &1.workbench)
  def evaluate(%WorkbenchEval{} = eval, user, action),
    do: recurse(eval, user, action, & &1.workbench)
  def evaluate(%WorkbenchEvalResult{} = result, user, action),
    do: recurse(result, user, action, & &1.workbench_eval)
  def evaluate(%WorkbenchWebhook{} = webhook, user, action),
    do: recurse(webhook, user, action, & &1.workbench)
  def evaluate(%WorkbenchChatbot{} = chatbot, user, action),
    do: recurse(chatbot, user, action, & &1.workbench)
  def evaluate(%Devbox{} = devbox, %User{} = user, action),
    do: recurse(devbox, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%WorkbenchDevbox{} = wd, user, action),
    do: recurse(wd, user, action, & &1.workbench)
  def evaluate(%DevboxInstance{} = inst, user, action) do
    Console.Devboxes.Billing.check_personal_access(inst, user) == :ok &&
      recurse(inst, user, action, & &1.workbench)
  end
  def evaluate(%DevboxSnapshot{} = snapshot, user, action),
    do: recurse(snapshot, user, action, & &1.workbench)
  def evaluate(%DevboxInstanceSession{} = session, user, action),
    do: recurse(session, user, action, & &1.instance)
  def evaluate(%DevboxInstanceInteraction{} = interaction, user, action),
    do: recurse(interaction, user, action, & &1.instance)
  def evaluate(%Monitor{} = monitor, %User{} = user, action),
    do: recurse(monitor, user, action, &(&1.service || &1.workbench))
  def evaluate(%Dashboard{} = dashboard, %User{} = user, action),
    do: recurse(dashboard, user, action, & &1.workbench)
  def evaluate(%GlobalService{} = global, %User{} = user, action) do
    recurse(global, user, action, fn
      %{project: %Project{} = project} -> project
      _ -> Settings.fetch()
    end)
  end
  def evaluate(%ManagedNamespace{} = ns, %User{} = user, action) do
    recurse(ns, user, action, fn
      %{project: %Project{} = project} -> project
      _ -> Settings.fetch()
    end)
  end
  def evaluate(%DeploymentSettings{} = settings, %User{} = user, action),
    do: recurse(settings, user, action)
  def evaluate(%PolicyConstraint{} = constraint, %User{} = user, action),
    do: recurse(constraint, user, action, & &1.cluster)
  def evaluate(%Stack{} = stack, %User{} = user, action),
    do: recurse(stack, user, action, & &1.project)
  def evaluate(%StackRun{} = run, %User{} = user, action),
    do: recurse(run, user, action, & &1.stack)
  def evaluate(%CustomStackRun{} = run, %User{} = user, action),
    do: recurse(run, user, action, & &1.stack)
  def evaluate(%RunStep{} = step, %User{} = user, action),
    do: recurse(step, user, action, & &1.run)
  def evaluate(%PinnedCustomResource{} = pcr, %User{} = user, action) do
    recurse(pcr, user, action, fn
      %{cluster: %Cluster{} = cluster} -> cluster
      _ -> Settings.fetch()
    end)
  end
  def evaluate(%PreviewEnvironmentTemplate{} = template, %User{} = user, action),
    do: recurse(template, user, action, & &1.flow)
  def evaluate(%Catalog{} = catalog, %User{} = user, action),
    do: recurse(catalog, user, action, & &1.project)
  def evaluate(%User{} = sa, %User{} = user, :assume), do: recurse(sa, user, :assume)
  def evaluate(%SharedSecret{} = share, %User{} = user, :consume), do: recurse(share, user, :notify)
  def evaluate(%CloudConnection{} = conn, %User{} = user, action),
    do: recurse(conn, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%AgentRuntime{} = runtime, %User{} = user, action),
    do: recurse(runtime, user, action, fn _ -> Settings.fetch() end)
  def evaluate(%AgentRun{} = run, %User{} = user, action),
    do: recurse(run, user, action, & &1.runtime)
  def evaluate(l, user, action) when is_list(l), do: Enum.any?(l, &evaluate(&1, user, action))
  def evaluate(_, _, _), do: false

  @bindings [:read_bindings, :write_bindings]
  @top_preloads [:read_bindings, :write_bindings, project: @bindings]
  @stack_preloads [:read_bindings, :write_bindings, project: @bindings, cluster: @bindings]

  @policy_cache Console.conf(:multilevel_cache)
  @policy_ttl :timer.minutes(1)

  @doc """
  `preload/1` for services on hot read-only paths, like authorizing service deltas, which fire on every
  agent sync.  The service's own bindings and its cluster's and flow's policy graphs are each cached by
  id, locally and in the partitioned cache shared across nodes, so a burst of events across one cluster's
  services costs one db lookup per cluster for the whole fleet rather than per event.  Binding changes
  can take up to a minute to apply here, so never use this to authorize writes.

  Clusters work the same way for cluster deltas, which fire on every agent ping.  The event's cluster is
  kept and only its bindings and project come from the cached graph, which service deltas share.

  Stacks get the read graph only (their bindings and project), for the stack deltas each run event sends.
  """
  @spec cached_preload(Service.t) :: Service.t
  @spec cached_preload(Cluster.t) :: Cluster.t
  @spec cached_preload(Stack.t) :: Stack.t
  def cached_preload(%Service{} = svc) do
    {read, write} = cached_bindings(svc)
    %{svc |
      read_bindings: read,
      write_bindings: write,
      cluster: cached_policy_graph(Cluster, svc.cluster_id),
      flow: cached_policy_graph(Flow, svc.flow_id)
    }
  end
  def cached_preload(%Cluster{id: id, project_id: project_id} = cluster) do
    case cached_policy_graph(Cluster, id) do
      %Cluster{project_id: ^project_id} = cached ->
        %{cluster | read_bindings: cached.read_bindings, write_bindings: cached.write_bindings, project: cached.project}
      _ -> preload(cluster)
    end
  end
  def cached_preload(%Stack{} = stack) do
    {read, write} = cached_bindings(stack)
    %{stack |
      read_bindings: read,
      write_bindings: write,
      project: cached_policy_graph(Project, stack.project_id)
    }
  end

  defp cached_bindings(%schema{id: id, read_bindings: read, write_bindings: write})
       when is_list(read) and is_list(write) do
    @policy_cache.put({:rbac_bindings, schema, id}, {read, write}, ttl: @policy_ttl)
    {read, write}
  end
  defp cached_bindings(%schema{id: id} = resource) do
    Console.Cache.fetch_or_store(@policy_cache, {:rbac_bindings, schema, id}, fn ->
      %{read_bindings: read, write_bindings: write} = Repo.preload(resource, @bindings)
      {read, write}
    end, ttl: @policy_ttl)
  end

  defp cached_policy_graph(_, nil), do: nil
  defp cached_policy_graph(schema, id) do
    Console.Cache.fetch_or_store(@policy_cache, {:rbac_preload, schema, id}, fn ->
      case Repo.get(schema, id) do
        nil -> nil
        found -> preload(found)
      end
    end, ttl: @policy_ttl, negative_ttl: @policy_ttl)
  end

  def preload(%PipelineContext{} = ctx), do: Repo.preload(ctx, [pipeline: @top_preloads])
  def preload(%PipelineGate{} = gate), do: Repo.preload(gate, [edge: [pipeline: @top_preloads]])
  def preload(%Pipeline{} = pipe), do: Repo.preload(pipe, @top_preloads ++ [flow: @top_preloads])
  def preload(%Service{} = service),
    do: Repo.preload(service, [:read_bindings, :write_bindings, cluster: @top_preloads, flow: @top_preloads])
  def preload(%Cluster{} = cluster),
    do: Repo.preload(cluster, @top_preloads)
  def preload(%Project{} = project),
    do: Repo.preload(project, @bindings)
  def preload(%OIDCProvider{} = oidc),
    do: Repo.preload(oidc, [:write_bindings])
  def preload(%AgentRuntime{} = runtime),
    do: Repo.preload(runtime, [:create_bindings])
  def preload(%AgentRun{} = run),
    do: Repo.preload(run, [runtime: [:create_bindings]])
  def preload(%RuntimeService{} = rs),
    do: Repo.preload(rs, [cluster: @top_preloads])
  def preload(%ClusterProvider{} = provider),
    do: Repo.preload(provider, @bindings)
  def preload(%ProviderCredential{} = cred),
    do: Repo.preload(cred, [provider: @bindings])
  def preload(%DeploymentSettings{} = settings),
    do: Repo.preload(settings, [:read_bindings, :write_bindings, :git_bindings, :create_bindings])
  def preload(%PrAutomation{} = pr),
    do: Repo.preload(pr, [:write_bindings, :create_bindings, catalog: @top_preloads, project: @bindings])
  def preload(%Catalog{} = pr),
    do: Repo.preload(pr, [:write_bindings, :create_bindings, :read_bindings, project: @bindings])
  def preload(%Observer{} = obs),
    do: Repo.preload(obs, [project: @bindings])
  def preload(%Flow{} = flow),
    do: Repo.preload(flow, @top_preloads)
  def preload(%McpServer{} = mcp),
    do: Repo.preload(mcp, @top_preloads)
  def preload(%PolicyConstraint{} = pr),
    do: Repo.preload(pr, [cluster: @top_preloads])
  def preload(%PinnedCustomResource{} = pcr),
    do: Repo.preload(pcr, [cluster: @top_preloads])
  def preload(%Stack{} = stack),
    do: Repo.preload(stack, @stack_preloads)
  def preload(%StackRun{} = pcr),
    do: Repo.preload(pcr, [stack: @stack_preloads])
  def preload(%GlobalService{} = global),
    do: Repo.preload(global, [project: @bindings])
  def preload(%ClusterRegistration{} = reg),
    do: Repo.preload(reg, [project: @bindings])
  def preload(%ClusterISOImage{} = reg),
    do: Repo.preload(reg, [project: @bindings])
  def preload(%ManagedNamespace{} = ns),
    do: Repo.preload(ns, [project: @bindings])
  def preload(%CustomStackRun{} = pcr),
    do: Repo.preload(pcr, [stack: @stack_preloads])
  def preload(%ClusterInsightComponent{} = comp),
    do: Repo.preload(comp, [cluster: @top_preloads])
  def preload(%VulnerabilityReport{} = comp),
    do: Repo.preload(comp, [cluster: @top_preloads])
  def preload(%RunStep{} = pcr), do: Repo.preload(pcr, run: [stack: @stack_preloads])
  def preload(%User{} = user), do: Repo.preload(user, [:assume_bindings])
  def preload(%SharedSecret{} = share), do: Repo.preload(share, [:notification_bindings])
  def preload(%PreviewEnvironmentTemplate{} = template),
    do: Repo.preload(template, [flow: @top_preloads])
  def preload(%TemporaryCredential{} = cred),
    do: Repo.preload(cred, [:request_bindings, :approve_bindings])
  def preload(%ComplianceReportGenerator{} = gen),
    do: Repo.preload(gen, [:read_bindings])
  def preload(%ServiceContext{} = ctx),
    do: Repo.preload(ctx, [project: @bindings])
  def preload(%CloudConnection{} = conn),
    do: Repo.preload(conn, [:read_bindings])
  def preload(%Sentinel{} = sentinel),
    do: Repo.preload(sentinel, [project: @bindings])
  def preload(%SentinelRun{} = run),
    do: Repo.preload(run, [sentinel: [project: @bindings]])
  def preload(%SentinelRunJob{} = job),
    do: Repo.preload(job, [sentinel_run: [sentinel: [project: @bindings]]])
  def preload(%ClusterUpgrade{} = upgrade),
    do: Repo.preload(upgrade, [cluster: @top_preloads])
  def preload(%ClusterUpgradeStep{} = step),
    do: Repo.preload(step, [upgrade: [cluster: @top_preloads]])
  def preload(%Workbench{} = workbench),
    do: Repo.preload(workbench, [:read_bindings, :write_bindings, project: @bindings])
  def preload(%WorkbenchPolicy{} = policy),
    do: Repo.preload(policy, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%BindingPolicy{} = policy),
    do: Repo.preload(policy, [policy: [project: @bindings], bind_policy: [project: @bindings]])
  def preload(%StackPolicy{} = policy),
    do: Repo.preload(policy, [stack: @stack_preloads])
  def preload(%Policy{} = policy),
    do: Repo.preload(policy, [project: @bindings])
  def preload(%WorkbenchTool{} = tool),
    do: Repo.preload(tool, [:read_bindings, :write_bindings, project: @bindings])
  def preload(%WorkbenchJob{} = job),
    do: Repo.preload(job, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%WorkbenchJobActivity{} = activity),
    do: Repo.preload(activity, [workbench_job: [workbench: [:read_bindings, :write_bindings, project: @bindings]]])
  def preload(%WorkbenchCron{} = cron),
    do: Repo.preload(cron, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%WorkbenchPrompt{} = prompt),
    do: Repo.preload(prompt, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%QueuedPrompt{} = prompt),
    do: Repo.preload(prompt, [workbench_job: [workbench: [:read_bindings, :write_bindings, project: @bindings]]])
  def preload(%WorkbenchSkill{} = skill),
    do: Repo.preload(skill, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%WorkbenchKnowledge{} = knowledge),
    do: Repo.preload(knowledge, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%WorkbenchEval{} = eval),
    do: Repo.preload(eval, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%WorkbenchEvalResult{} = result),
    do:
      Repo.preload(result, [
        workbench_eval: [workbench: [:read_bindings, :write_bindings, project: @bindings]],
        workbench_job: [workbench: [:read_bindings, :write_bindings, project: @bindings]]
      ])
  def preload(%WorkbenchWebhook{} = webhook),
    do: Repo.preload(webhook, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%WorkbenchChatbot{} = chatbot),
    do: Repo.preload(chatbot, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%Devbox{} = devbox),
    do: Repo.preload(devbox, [:create_bindings])
  def preload(%WorkbenchDevbox{} = wd),
    do: Repo.preload(wd, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%DevboxInstance{} = inst),
    do: Repo.preload(inst, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%DevboxSnapshot{} = snapshot),
    do: Repo.preload(snapshot, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(%DevboxInstanceSession{} = session),
    do: Repo.preload(session, [instance: [workbench: [:read_bindings, :write_bindings, project: @bindings]]])
  def preload(%DevboxInstanceInteraction{} = interaction),
    do: Repo.preload(interaction, [instance: [workbench: [:read_bindings, :write_bindings, project: @bindings]]])
  def preload(%ObservabilityWebhook{} = webhook),
    do: Repo.preload(webhook, [:read_bindings, :write_bindings])
  def preload(%IssueWebhook{} = webhook),
    do: Repo.preload(webhook, [:read_bindings, :write_bindings])
  def preload(%ChatConnection{} = conn),
    do: Repo.preload(conn, [:read_bindings, :write_bindings])
  def preload(%ChatbotMessage{} = msg),
    do:
      Repo.preload(msg, [
        workbench_job: [workbench: [:read_bindings, :write_bindings, project: @bindings]],
        chat_connection: [:read_bindings, :write_bindings]
      ])
  def preload(%Monitor{} = monitor),
    do: Repo.preload(monitor, [
      service: [:read_bindings, :write_bindings, cluster: @top_preloads, flow: @top_preloads],
      workbench: [:read_bindings, :write_bindings, project: @bindings]
    ])
  def preload(%Dashboard{} = dashboard),
    do: Repo.preload(dashboard, [workbench: [:read_bindings, :write_bindings, project: @bindings]])
  def preload(pass), do: pass

  defp recurse(resource, user, action, func \\ fn _ -> nil end)
  defp recurse(%{} = resource, user, action, next) do
    resource = preload(resource)

    bindings(resource, action)
    |> has_binding?(user)
    |> case do
      true -> true
      _ -> evaluate(next.(resource), user, action)
    end
  end
  defp recurse(_, _, _, _), do: false

  defp recurse_all(%{} = resource, user, action, next) do
    resource = preload(resource)

    bindings(resource, action)
    |> has_binding?(user)
    |> case do
      true -> true
      _ -> next.(resource) |> Enum.all?(&evaluate(&1, user, action))
    end
  end
  defp recurse_all(_, _, _, _), do: false

  defp has_binding?([_ | _] = bindings, %User{id: id} = user) do
    users = Enum.filter(bindings, & &1.user_id) |> MapSet.new(& &1.user_id)
    groups = Enum.filter(bindings, & &1.group_id) |> MapSet.new(& &1.group_id)
    with false <- MapSet.member?(users, id),
      do: has_group?(groups, user)
  end
  defp has_binding?(_, _), do: false

  # an elevation lapses mid request or job the moment it expires, see `Console.Schema.Group.live/2`
  defp has_group?(groups, %User{groups: [_ | _] = ugroups}), do: Enum.any?(Group.live(ugroups), &MapSet.member?(groups, &1.id))
  defp has_group?(_, _), do: false

  defp bindings(resource, action) do
    case binding_key(action) do
      l when is_list(l) -> Enum.flat_map(l, & Map.get(resource, &1) || [])
      k -> Map.get(resource, k)
    end
  end

  defp binding_key(:read), do: [:read_bindings, :write_bindings]
  defp binding_key(:write), do: :write_bindings
  defp binding_key(:git), do: :git_bindings
  defp binding_key(:create), do: [:create_bindings, :write_bindings]
  defp binding_key(:assume), do: :assume_bindings
  defp binding_key(:notify), do: :notification_bindings
  defp binding_key(:request), do: :request_bindings
  defp binding_key(:approve), do: :approve_bindings
  defp binding_key(_), do: []
end
