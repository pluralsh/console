defimpl Console.PubSub.Siemable, for: [
  Console.PubSub.AgentMigrationCreated,
  Console.PubSub.CatalogCreated,
  Console.PubSub.CatalogDeleted,
  Console.PubSub.CatalogUpdated,
  Console.PubSub.ClusterCreated,
  Console.PubSub.ClusterDeleted,
  Console.PubSub.ClusterRestoreCreated,
  Console.PubSub.ClusterUpdated,
  Console.PubSub.ClusterUpgradeCreated,
  Console.PubSub.DeploymentSettingsUpdated,
  Console.PubSub.FlowCreated,
  Console.PubSub.FlowDeleted,
  Console.PubSub.FlowUpdated,
  Console.PubSub.GitRepositoryCreated,
  Console.PubSub.GitRepositoryDeleted,
  Console.PubSub.GitRepositoryUpdated,
  Console.PubSub.GlobalServiceCreated,
  Console.PubSub.GlobalServiceDeleted,
  Console.PubSub.GlobalServiceUpdated,
  Console.PubSub.ManagedNamespaceCreated,
  Console.PubSub.ManagedNamespaceDeleted,
  Console.PubSub.ManagedNamespaceUpdated,
  Console.PubSub.ObjectStoreCreated,
  Console.PubSub.ObjectStoreDeleted,
  Console.PubSub.ObjectStoreUpdated,
  Console.PubSub.PipelineContextCreated,
  Console.PubSub.PipelineDeleted,
  Console.PubSub.PipelineGateApproved,
  Console.PubSub.PipelineUpserted,
  Console.PubSub.PrAutomationCreated,
  Console.PubSub.PrAutomationDeleted,
  Console.PubSub.PrAutomationUpdated,
  Console.PubSub.PreviewEnvironmentTemplateCreated,
  Console.PubSub.PreviewEnvironmentTemplateUpdated,
  Console.PubSub.ProviderCreated,
  Console.PubSub.ProviderCredentialCreated,
  Console.PubSub.ProviderCredentialDeleted,
  Console.PubSub.ProviderDeleted,
  Console.PubSub.ProviderUpdated,
  Console.PubSub.PullRequestCreated,
  Console.PubSub.ServiceCreated,
  Console.PubSub.ServiceDeleted,
  Console.PubSub.ServiceManifestsRequested,
  Console.PubSub.ServiceUpdated,
  Console.PubSub.SharedSecretCreated,
  Console.PubSub.StackCreated,
  Console.PubSub.StackDeleted,
  Console.PubSub.StackDetached,
  Console.PubSub.StackUpdated,
  Console.PubSub.WorkbenchChatbotCreated,
  Console.PubSub.WorkbenchChatbotDeleted,
  Console.PubSub.WorkbenchChatbotUpdated,
  Console.PubSub.WorkbenchCreated,
  Console.PubSub.WorkbenchCronCreated,
  Console.PubSub.WorkbenchCronDeleted,
  Console.PubSub.WorkbenchCronUpdated,
  Console.PubSub.WorkbenchDeleted,
  Console.PubSub.WorkbenchEvalCreated,
  Console.PubSub.WorkbenchEvalDeleted,
  Console.PubSub.WorkbenchEvalUpdated,
  Console.PubSub.WorkbenchJobCreated,
  Console.PubSub.WorkbenchJobUpdated,
  Console.PubSub.WorkbenchKnowledgeCreated,
  Console.PubSub.WorkbenchKnowledgeDeleted,
  Console.PubSub.WorkbenchKnowledgeUpdated,
  Console.PubSub.WorkbenchPolicyCreated,
  Console.PubSub.WorkbenchPolicyDeleted,
  Console.PubSub.WorkbenchPolicyUpdated,
  Console.PubSub.WorkbenchPromptCreated,
  Console.PubSub.WorkbenchPromptDeleted,
  Console.PubSub.WorkbenchPromptUpdated,
  Console.PubSub.WorkbenchQueuedPromptCreated,
  Console.PubSub.WorkbenchQueuedPromptDeleted,
  Console.PubSub.WorkbenchSkillCreated,
  Console.PubSub.WorkbenchSkillDeleted,
  Console.PubSub.WorkbenchSkillUpdated,
  Console.PubSub.WorkbenchToolCreated,
  Console.PubSub.WorkbenchToolDeleted,
  Console.PubSub.WorkbenchToolUpdated,
  Console.PubSub.WorkbenchUpdated,
  Console.PubSub.WorkbenchWebhookCreated,
  Console.PubSub.WorkbenchWebhookDeleted,
  Console.PubSub.WorkbenchWebhookUpdated
] do
  alias Console.Schema.User
  alias Console.Siem.{Event, Events}

  # internal automation acts as console@plural.sh, and events without a human or service account actor are
  # system driven (eg agent syncs) rather than something to audit
  def siem(%{actor: %User{email: "console@plural.sh"}}), do: :ok
  def siem(%{actor: %User{} = actor, item: item} = event) do
    {type, action} = Events.describe(@for)

    Event.new(
      category: :api,
      type: type,
      action: action,
      actor: Event.actor(actor),
      item: Events.item(item),
      context: Event.context(Map.get(event, :context))
    )
  end
  def siem(_), do: :ok
end

defimpl Console.PubSub.Siemable, for: [Console.PubSub.UserCreated, Console.PubSub.TemporaryTokenCreated] do
  alias Console.Siem.{Event, Events}

  # the user is the item here, and acts as their own actor
  def siem(%{item: user} = event) do
    {type, action} = Events.describe(@for)

    Event.new(
      category: :api,
      type: type,
      action: action,
      actor: Event.actor(user),
      item: Events.item(user),
      context: Event.context(Map.get(event, :context))
    )
  end
end
