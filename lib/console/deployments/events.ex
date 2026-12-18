defmodule Console.PubSub.ServiceCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ServiceUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ServiceDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ServiceComponentsUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ServiceHardDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ServiceManifestsRequested, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ServiceDependenciesUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ClusterCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ClusterUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ClusterDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ClusterPinged, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ClusterUpgradeCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ProviderCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ProviderUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ProviderDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ProviderCredentialCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ProviderCredentialDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.AgentMigrationCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.GitRepositoryCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.GitRepositoryUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.GitRepositoryDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.DeploymentSettingsUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.GlobalServiceCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.GlobalServiceUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.GlobalServiceDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PipelineUpserted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PipelineDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PipelineStageUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PipelineContextCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PipelineGateApproved, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PipelineGateUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PipelineEdgeUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PromotionCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ClusterRestoreCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ObjectStoreCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ObjectStoreUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ObjectStoreDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PullRequestCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PullRequestUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PullRequestMergeCronSet, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ManagedNamespaceCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ManagedNamespaceUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ManagedNamespaceDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.StackCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackDetached, do: use Piazza.PubSub.Event
# a run wrote its stack (status, sha, state), unlike StackUpdated which is for edits to the stack itself
defmodule Console.PubSub.StackStatusChanged, do: use Piazza.PubSub.Event

defmodule Console.PubSub.StackRunCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackRunUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackRunDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackRunCompleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.RunLogsCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.RunStepUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.SharedSecretCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.AppNotificationCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ServiceInsight, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackInsight, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ClusterInsight, do: use Piazza.PubSub.Event
defmodule Console.PubSub.StackStateInsight, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AlertInsight, do: use Piazza.PubSub.Event

defmodule Console.PubSub.AlertCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AlertResolutionCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ScmWebhook, do: use Piazza.PubSub.Event

defmodule Console.PubSub.FlowCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.FlowUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.FlowDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PreviewEnvironmentTemplateCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PreviewEnvironmentTemplateUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PreviewEnvironmentTemplateDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PreviewEnvironmentInstanceCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PreviewEnvironmentInstanceUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PreviewEnvironmentInstanceDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.AgentRunCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AgentRunUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AgentRunDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AgentPromptCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AgentMessageCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AgentMessageUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.AgentMessageStdoutCreated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PrAutomationCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PrAutomationUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PrAutomationDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.CatalogCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.CatalogUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.CatalogDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.SentinelRunCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.SentinelRunUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.SentinelRunDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.SentinelRunJobCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.SentinelRunJobUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.WorkbenchCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchJobCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchJobUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchJobDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchJobActivityCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchJobActivityUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchToolCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchToolUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchToolDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchCronCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchCronUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchCronDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchPromptCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchPromptUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchPromptDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchQueuedPromptCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchQueuedPromptUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchQueuedPromptDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchSkillCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchSkillUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchSkillDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchKnowledgeCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchKnowledgeUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchKnowledgeDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchEvalCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchEvalUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchEvalDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchEvalResultCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchWebhookCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchWebhookUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchWebhookDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchChatbotCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchChatbotUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchChatbotDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.DashboardCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.DashboardUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.DashboardDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.MonitorCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.MonitorUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.MonitorDeleted, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchJobThoughtCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchPolicyCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchPolicyUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.WorkbenchPolicyDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PolicyUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.PolicyDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.PolicySampled do
  defstruct [:ids, :input, :result]
end

defmodule Console.PubSub.IssueCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.IssueUpdated, do: use Piazza.PubSub.Event

defmodule Console.PubSub.IssueWebhookCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.IssueWebhookUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.IssueWebhookDeleted, do: use Piazza.PubSub.Event

defmodule Console.PubSub.ObservabilityWebhookCreated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ObservabilityWebhookUpdated, do: use Piazza.PubSub.Event
defmodule Console.PubSub.ObservabilityWebhookDeleted, do: use Piazza.PubSub.Event
