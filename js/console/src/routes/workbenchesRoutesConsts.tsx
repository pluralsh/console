import { matchPath } from 'react-router-dom'
import { type AgentRunDevboxFragment, AgentRunStatus } from 'generated/graphql'
import {
  AI_AGENT_RUN_BACK_LABEL_PARAM,
  AI_AGENT_RUN_BACK_SOURCE_PARAM,
  AI_AGENT_RUN_BACK_TO_PARAM,
} from './aiRoutesConsts'

export const WORKBENCHES_ABS_PATH = '/workbenches'

export const WORKBENCHES_TOOLS_PARAM_ID = 'toolId'
export const WORKBENCH_PARAM_ID = 'workbenchId'
export const WORKBENCHES_CRON_PARAM_ID = 'cronId'
export const WORKBENCHES_SAVED_PROMPT_PARAM_ID = 'savedPromptId'
export const WORKBENCHES_WEBHOOK_PARAM_ID = 'webhookId'
export const WORKBENCHES_CHATBOT_PARAM_ID = 'chatbotId'
export const WORKBENCHES_CREATE_REL_PATH = 'create'
export const WORKBENCHES_EDIT_REL_PATH = 'edit'
export const WORKBENCHES_CRON_SCHEDULES_REL_PATH = 'cron-schedules'
export const WORKBENCHES_SAVED_PROMPTS_REL_PATH = 'saved-prompts'
export const WORKBENCHES_WEBHOOK_TRIGGERS_REL_PATH = 'webhook-triggers'
export const WORKBENCHES_CHATBOTS_REL_PATH = 'chatbots'
export const WORKBENCH_EVAL_SETTINGS_REL_PATH = 'eval-settings'
export const WORKBENCHES_WEBHOOK_TRIGGERS_CREATE_WEBHOOK_REL_PATH =
  'create-webhook'
export const WORKBENCHES_WEBHOOK_SELECTED_QUERY_PARAM = 'selectedWebhook'
export const WORKBENCHES_CHATBOTS_CREATE_CHATBOT_REL_PATH = 'create-chatbot'
export const WORKBENCHES_CHATBOT_SELECTED_QUERY_PARAM = 'selectedChatbot'

export const WORKBENCHES_TOOLS_REL_PATH = 'tools'
export const WORKBENCHES_TOOLS_ADD_REL_PATH = 'integrations'
export const WORKBENCHES_TOOLS_YOUR_REL_PATH = 'configured-tools'
export const WORKBENCHES_EVALS_REL_PATH = 'evals'
export const WORKBENCHES_USAGE_REL_PATH = 'usage'
export const WORKBENCH_EVAL_RESULT_PARAM_ID = 'evalResultId'
export const WORKBENCHES_ALERTS_REL_PATH = 'alerts'
export const WORKBENCHES_ISSUES_REL_PATH = 'issues'
export const WORKBENCHES_TOOLS_ABS_PATH = `${WORKBENCHES_ABS_PATH}/${WORKBENCHES_TOOLS_ADD_REL_PATH}`
export const WORKBENCHES_TOOLS_ADD_ABS_PATH = `${WORKBENCHES_ABS_PATH}/${WORKBENCHES_TOOLS_ADD_REL_PATH}`
export const WORKBENCHES_TOOLS_YOUR_ABS_PATH = `${WORKBENCHES_ABS_PATH}/${WORKBENCHES_TOOLS_YOUR_REL_PATH}`
export const WORKBENCHES_TOOLS_CREATE_ABS_PATH = `${WORKBENCHES_TOOLS_ABS_PATH}/${WORKBENCHES_CREATE_REL_PATH}`
export const WORKBENCHES_TOOLS_CREATE_CLOUD_CONNECTION_REL_PATH =
  'create-cloud-connection'
export const WORKBENCHES_TOOLS_CREATE_CLOUD_CONNECTION_ABS_PATH = `${WORKBENCHES_TOOLS_CREATE_ABS_PATH}/${WORKBENCHES_TOOLS_CREATE_CLOUD_CONNECTION_REL_PATH}`
export const CLOUD_CONNECTION_SELECTED_QUERY_PARAM = 'selectedCloudConnection'
export const WORKBENCHES_TOOLS_CREATE_MCP_SERVER_REL_PATH = 'create-mcp-server'
export const WORKBENCHES_TOOLS_CREATE_MCP_SERVER_ABS_PATH = `${WORKBENCHES_TOOLS_CREATE_ABS_PATH}/${WORKBENCHES_TOOLS_CREATE_MCP_SERVER_REL_PATH}`
export const MCP_SERVER_SELECTED_QUERY_PARAM = 'selectedMcpServer'
export const WORKBENCHES_TOOLS_RETURN_WORKBENCH_QUERY_PARAM =
  'returnToWorkbench'
export const WORKBENCH_ADDED_TOOL_QUERY_PARAM = 'addedTool'

export const getWorkbenchToolsAddAbsPath = (
  returnWorkbenchId?: Nullable<string>
) =>
  returnWorkbenchId
    ? `${WORKBENCHES_TOOLS_ADD_ABS_PATH}?${new URLSearchParams({ [WORKBENCHES_TOOLS_RETURN_WORKBENCH_QUERY_PARAM]: returnWorkbenchId })}`
    : WORKBENCHES_TOOLS_ADD_ABS_PATH

export const withReturnWorkbenchParam = (
  params: URLSearchParams,
  source: URLSearchParams
) => {
  const returnWorkbenchId = source.get(
    WORKBENCHES_TOOLS_RETURN_WORKBENCH_QUERY_PARAM
  )
  if (returnWorkbenchId)
    params.set(
      WORKBENCHES_TOOLS_RETURN_WORKBENCH_QUERY_PARAM,
      returnWorkbenchId
    )
  return params
}
export const WORKBENCHES_TOOLS_EDIT_ABS_PATH = `${WORKBENCHES_TOOLS_YOUR_ABS_PATH}/:${WORKBENCHES_TOOLS_PARAM_ID}/${WORKBENCHES_EDIT_REL_PATH}`
export const getWorkbenchToolEditAbsPath = (toolId: Nullable<string>) =>
  `${WORKBENCHES_TOOLS_YOUR_ABS_PATH}/${toolId ?? ''}/${WORKBENCHES_EDIT_REL_PATH}`

export const WORKBENCHES_CREATE_ABS_PATH = `${WORKBENCHES_ABS_PATH}/${WORKBENCHES_CREATE_REL_PATH}`

// a single workbench's page; append `/*` to also match the pages under it
export const WORKBENCH_ABS_PATH_MATCHER = `${WORKBENCHES_ABS_PATH}/:${WORKBENCH_PARAM_ID}`
// top-level workbenches pages whose paths look like a single workbench's
const WORKBENCHES_TOP_LEVEL_SEGMENTS = new Set([
  WORKBENCHES_CREATE_REL_PATH,
  WORKBENCHES_TOOLS_REL_PATH,
  WORKBENCHES_TOOLS_ADD_REL_PATH,
  WORKBENCHES_TOOLS_YOUR_REL_PATH,
  WORKBENCHES_EVALS_REL_PATH,
  WORKBENCHES_USAGE_REL_PATH,
  WORKBENCHES_ALERTS_REL_PATH,
  WORKBENCHES_ISSUES_REL_PATH,
])

// the workbench a path is on, if it's one of a single workbench's pages
export function workbenchIdFromPath(pathname: string): string | null {
  const id = matchPath(`${WORKBENCH_ABS_PATH_MATCHER}/*`, pathname)?.params[
    WORKBENCH_PARAM_ID
  ]
  return id && !WORKBENCHES_TOP_LEVEL_SEGMENTS.has(id) ? id : null
}

// a workbench's devboxes pages, where the app sidebar can collapse for room
export const isWorkbenchDevboxesPath = (pathname: string) =>
  !!workbenchIdFromPath(pathname) &&
  !!matchPath(
    `${WORKBENCH_ABS_PATH_MATCHER}/${WORKBENCH_DEVBOXES_REL_PATH}/*`,
    pathname
  )

export const getWorkbenchAbsPath = (workbenchId: Nullable<string>) =>
  `${WORKBENCHES_ABS_PATH}/${workbenchId ?? ''}`

// opens the workbench edit form on a step; `devboxes` is the coding agent
// step's devboxes tab
export const WORKBENCH_EDIT_STEP_QUERY_PARAM = 'step'
export const WORKBENCH_EDIT_DEVBOXES_STEP = 'devboxes'
export const getWorkbenchEditDevboxesAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_EDIT_REL_PATH}?${WORKBENCH_EDIT_STEP_QUERY_PARAM}=${WORKBENCH_EDIT_DEVBOXES_STEP}`

export const WORKBENCH_LAUNCH_BACK_SOURCE = 'send-to-workbench'

export type WorkbenchLaunchRouteState = {
  prompt?: string
}

export const getWorkbenchLaunchAbsPath = ({
  workbenchId,
  backTo,
  backLabel,
}: {
  workbenchId: string
  backTo?: string
  backLabel?: string
}) => {
  const path = getWorkbenchAbsPath(workbenchId)
  if (!backTo) return path

  const params = new URLSearchParams({
    [AI_AGENT_RUN_BACK_SOURCE_PARAM]: WORKBENCH_LAUNCH_BACK_SOURCE,
    [AI_AGENT_RUN_BACK_TO_PARAM]: backTo,
    ...(backLabel ? { [AI_AGENT_RUN_BACK_LABEL_PARAM]: backLabel } : {}),
  })

  return `${path}?${params}`
}

export const getWorkbenchCronSchedulesAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_CRON_SCHEDULES_REL_PATH}`

export const getWorkbenchCronScheduleCreateAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchCronSchedulesAbsPath(workbenchId)}/${WORKBENCHES_CREATE_REL_PATH}`

export const getWorkbenchCronScheduleEditAbsPath = ({
  workbenchId,
  cronId,
}: {
  workbenchId: Nullable<string>
  cronId: Nullable<string>
}) =>
  `${getWorkbenchCronSchedulesAbsPath(workbenchId)}/${cronId ?? ''}/${WORKBENCHES_EDIT_REL_PATH}`

export const getWorkbenchSavedPromptsAbsPath = (
  workbenchId: Nullable<string>
) => `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_SAVED_PROMPTS_REL_PATH}`

export const getWorkbenchSavedPromptCreateAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchSavedPromptsAbsPath(workbenchId)}/${WORKBENCHES_CREATE_REL_PATH}`

export const getWorkbenchSavedPromptEditAbsPath = ({
  workbenchId,
  savedPromptId,
}: {
  workbenchId: Nullable<string>
  savedPromptId: Nullable<string>
}) =>
  `${getWorkbenchSavedPromptsAbsPath(workbenchId)}/${savedPromptId ?? ''}/${WORKBENCHES_EDIT_REL_PATH}`

export const getWorkbenchWebhookTriggersAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_WEBHOOK_TRIGGERS_REL_PATH}`

export const getWorkbenchWebhookTriggerCreateAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchWebhookTriggersAbsPath(workbenchId)}/${WORKBENCHES_CREATE_REL_PATH}`

export const getWorkbenchWebhookTriggerCreateWebhookAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchWebhookTriggersAbsPath(workbenchId)}/${WORKBENCHES_WEBHOOK_TRIGGERS_CREATE_WEBHOOK_REL_PATH}`

export const getWorkbenchWebhookTriggerEditAbsPath = ({
  workbenchId,
  webhookId,
}: {
  workbenchId: Nullable<string>
  webhookId: Nullable<string>
}) =>
  `${getWorkbenchWebhookTriggersAbsPath(workbenchId)}/${webhookId ?? ''}/${WORKBENCHES_EDIT_REL_PATH}`

export const getWorkbenchChatbotsAbsPath = (workbenchId: Nullable<string>) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_CHATBOTS_REL_PATH}`

export const getWorkbenchChatbotCreateAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchChatbotsAbsPath(workbenchId)}/${WORKBENCHES_CREATE_REL_PATH}`

export const getWorkbenchChatbotEditAbsPath = ({
  workbenchId,
  chatbotId,
}: {
  workbenchId: Nullable<string>
  chatbotId: Nullable<string>
}) =>
  `${getWorkbenchChatbotsAbsPath(workbenchId)}/${chatbotId ?? ''}/${WORKBENCHES_EDIT_REL_PATH}`

export const getWorkbenchEvalSettingsAbsPath = (
  workbenchId: Nullable<string>
) => `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCH_EVAL_SETTINGS_REL_PATH}`

export const getWorkbenchEvalsAbsPath = (workbenchId: Nullable<string>) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_EVALS_REL_PATH}`

export const getWorkbenchEvalResultAbsPath = ({
  workbenchId,
  evalResultId,
}: {
  workbenchId: Nullable<string>
  evalResultId: Nullable<string>
}) =>
  evalResultId
    ? `${getWorkbenchEvalsAbsPath(workbenchId)}/${encodeURIComponent(evalResultId)}`
    : getWorkbenchEvalsAbsPath(workbenchId)

export const getWorkbenchJobAbsPath = ({
  workbenchId,
  jobId,
}: {
  workbenchId: string
  jobId: string
}) => `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCH_JOBS_REL_PATH}/${jobId}`

export const WORKBENCH_JOBS_REL_PATH = 'jobs'
export const WORKBENCH_JOBS_PARAM_JOB = 'jobId'
export const WORKBENCH_JOB_ABS_PATH = getWorkbenchJobAbsPath({
  workbenchId: `:${WORKBENCH_PARAM_ID}`,
  jobId: `:${WORKBENCH_JOBS_PARAM_JOB}`,
})

export const WORKBENCH_WEBHOOK_TRIGGERS_PATH_MATCHER_ABS = `${WORKBENCHES_ABS_PATH}/:${WORKBENCH_PARAM_ID}/${WORKBENCHES_WEBHOOK_TRIGGERS_REL_PATH}/*`
export const WORKBENCH_CHATBOTS_PATH_MATCHER_ABS = `${WORKBENCHES_ABS_PATH}/:${WORKBENCH_PARAM_ID}/${WORKBENCHES_CHATBOTS_REL_PATH}/*`
export const WORKBENCH_JOBS_PATH_MATCHER_ABS = `${WORKBENCHES_ABS_PATH}/:${WORKBENCH_PARAM_ID}/${WORKBENCH_JOBS_REL_PATH}/*`
export const WORKBENCH_TOOLS_ADD_PATH_MATCHER_ABS = `${WORKBENCHES_TOOLS_ADD_ABS_PATH}/*`
export const WORKBENCH_TOOLS_YOUR_PATH_MATCHER_ABS = `${WORKBENCHES_TOOLS_YOUR_ABS_PATH}/*`

export const WORKBENCHES_MONITORING_REL_PATH = 'monitoring'
export const WORKBENCH_MONITORING_DASHBOARDS_REL_PATH = 'dashboards'
export const WORKBENCH_MONITORING_MONITORS_REL_PATH = 'monitors'
export const WORKBENCH_MONITORING_DASHBOARD_PARAM_ID = 'monitoringDashboardId'
export const WORKBENCH_MONITORING_MONITOR_PARAM_ID = 'monitoringMonitorId'

export const getWorkbenchMonitoringAbsPath = (workbenchId: Nullable<string>) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_MONITORING_REL_PATH}`

export const getWorkbenchMonitoringDashboardCreateAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchMonitoringAbsPath(workbenchId)}/${WORKBENCH_MONITORING_DASHBOARDS_REL_PATH}/${WORKBENCHES_CREATE_REL_PATH}`

export const getWorkbenchMonitoringMonitorCreateAbsPath = (
  workbenchId: Nullable<string>
) =>
  `${getWorkbenchMonitoringAbsPath(workbenchId)}/${WORKBENCH_MONITORING_MONITORS_REL_PATH}/${WORKBENCHES_CREATE_REL_PATH}`

export const getWorkbenchMonitoringDashboardAbsPath = ({
  workbenchId,
  dashboardId,
}: {
  workbenchId: Nullable<string>
  dashboardId: Nullable<string>
}) =>
  `${getWorkbenchMonitoringAbsPath(workbenchId)}/${WORKBENCH_MONITORING_DASHBOARDS_REL_PATH}/${dashboardId ?? ''}`

export const getWorkbenchMonitoringMonitorAbsPath = ({
  workbenchId,
  monitorId,
}: {
  workbenchId: Nullable<string>
  monitorId: Nullable<string>
}) =>
  `${getWorkbenchMonitoringAbsPath(workbenchId)}/${WORKBENCH_MONITORING_MONITORS_REL_PATH}/${monitorId ?? ''}`

export const WORKBENCH_MONITORING_MONITOR_SETTINGS_REL_PATH = 'settings'

export const getWorkbenchMonitoringMonitorSettingsAbsPath = ({
  workbenchId,
  monitorId,
}: {
  workbenchId: Nullable<string>
  monitorId: Nullable<string>
}) =>
  `${getWorkbenchMonitoringMonitorAbsPath({ workbenchId, monitorId })}/${WORKBENCH_MONITORING_MONITOR_SETTINGS_REL_PATH}`

export const WORKBENCHES_FILES_REL_PATH = 'files'
export const WORKBENCH_FILES_PATH_QUERY_PARAM = 'path'

export const getWorkbenchFilesAbsPath = (
  workbenchId: Nullable<string>,
  path?: Nullable<string>
) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCHES_FILES_REL_PATH}${
    path
      ? `?${new URLSearchParams({ [WORKBENCH_FILES_PATH_QUERY_PARAM]: path })}`
      : ''
  }`

export const WORKBENCH_DEVBOXES_REL_PATH = 'devboxes'
export const WORKBENCH_DEVBOX_INSTANCES_REL_PATH = 'instances'
export const WORKBENCH_DEVBOX_INSTANCE_PARAM_ID = 'devboxInstanceId'
export const WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM = 'devbox'
export const WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM = 'snapshot'
export const WORKBENCH_DEVBOX_THREAD_QUERY_PARAM = 'thread'
export const WORKBENCH_DEVBOX_TAB_QUERY_PARAM = 'tab'
export const WORKBENCH_DEVBOX_VIEW_QUERY_PARAM = 'view'
export const WORKBENCH_DEVBOX_FILE_QUERY_PARAM = 'file'
export const WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM = 'change'
export const WORKBENCH_DEVBOX_PR_QUERY_PARAM = 'pr'
export const WORKBENCH_DEVBOX_POSITION_QUERY_PARAM = 'position'
// the devboxes root opens the latest live instance unless this asks to create one
export const WORKBENCH_DEVBOX_NEW_QUERY_PARAM = 'new'

export const getWorkbenchDevboxesAbsPath = (workbenchId: Nullable<string>) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCH_DEVBOXES_REL_PATH}`

export const getWorkbenchDevboxStartAbsPath = ({
  workbenchId,
  devboxId,
  snapshotId,
}: {
  workbenchId: Nullable<string>
  devboxId?: Nullable<string>
  snapshotId?: Nullable<string>
}) => {
  const params = new URLSearchParams({
    [WORKBENCH_DEVBOX_NEW_QUERY_PARAM]: '1',
  })
  if (devboxId) params.set(WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM, devboxId)
  if (snapshotId)
    params.set(WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM, snapshotId)
  return `${getWorkbenchDevboxesAbsPath(workbenchId)}?${params}`
}

export const getWorkbenchDevboxInstanceAbsPath = ({
  workbenchId,
  instanceId,
  threadId,
  position,
  tab,
}: {
  workbenchId: Nullable<string>
  instanceId: Nullable<string>
  threadId?: Nullable<string>
  position?: Nullable<number | string>
  tab?: Nullable<string>
}) => {
  const params = new URLSearchParams()
  if (threadId) params.set(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM, threadId)
  if (position !== null && position !== undefined)
    params.set(WORKBENCH_DEVBOX_POSITION_QUERY_PARAM, `${position}`)
  if (tab) params.set(WORKBENCH_DEVBOX_TAB_QUERY_PARAM, tab)
  const query = params.toString()
  return `${getWorkbenchDevboxesAbsPath(workbenchId)}/${WORKBENCH_DEVBOX_INSTANCES_REL_PATH}/${instanceId ?? ''}${query ? `?${query}` : ''}`
}

export const WORKBENCH_DEVBOX_INSTANCE_REL_PATH = `${WORKBENCH_DEVBOXES_REL_PATH}/${WORKBENCH_DEVBOX_INSTANCES_REL_PATH}/:${WORKBENCH_DEVBOX_INSTANCE_PARAM_ID}`

export function getAgentRunThreadPath(run: AgentRunDevboxFragment) {
  const { devboxWorkbenchId, devboxInstanceId, devboxInstanceSessionId } = run
  if (!devboxWorkbenchId || !devboxInstanceId || !devboxInstanceSessionId)
    return null

  return getWorkbenchDevboxInstanceAbsPath({
    workbenchId: devboxWorkbenchId,
    instanceId: devboxInstanceId,
    threadId: devboxInstanceSessionId,
  })
}
export function shouldOpenAgentRunThread(
  status: Nullable<AgentRunStatus>,
  view: string | null
) {
  return (
    view !== 'summary' &&
    status !== AgentRunStatus.Failed &&
    status !== AgentRunStatus.Cancelled
  )
}
export const WORKBENCH_DEVBOX_INSTANCE_ABS_PATH = `${WORKBENCHES_ABS_PATH}/:${WORKBENCH_PARAM_ID}/${WORKBENCH_DEVBOX_INSTANCE_REL_PATH}`

// an edit tool call made through the workbench MCP server, waiting on a user's approval; the server links here
export const WORKBENCH_MCP_APPROVALS_REL_PATH = 'mcp-approvals'
export const WORKBENCH_MCP_APPROVAL_PARAM_ID = 'mcpApprovalId'
export const WORKBENCH_MCP_APPROVAL_REL_PATH = `${WORKBENCH_MCP_APPROVALS_REL_PATH}/:${WORKBENCH_MCP_APPROVAL_PARAM_ID}`

export const getWorkbenchMcpApprovalAbsPath = ({
  workbenchId,
  approvalId,
}: {
  workbenchId: Nullable<string>
  approvalId: Nullable<string>
}) =>
  `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCH_MCP_APPROVALS_REL_PATH}/${approvalId ?? ''}`
