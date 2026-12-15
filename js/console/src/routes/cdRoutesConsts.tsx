import { getAgentRunAbsPath } from './aiRoutesConsts'
import { FLOW_ABS_PATH, getFlowDetailsPath } from './flowRoutesConsts'

function encodeSlashes(str: string) {
  return str.replaceAll('/', '%2F')
}

export const CD_REL_PATH = 'cd' as const
export const CD_ABS_PATH = `/${CD_REL_PATH}` as const
export const CLUSTERS_REL_PATH = 'clusters' as const
export const SERVICES_REL_PATH = 'services' as const
export const SERVICES_TREE_REL_PATH = 'tree' as const
export const PIPELINES_REL_PATH = 'pipelines' as const
export const PIPELINES_ABS_PATH =
  `${CD_ABS_PATH}/${PIPELINES_REL_PATH}` as const
export const OBSERVERS_REL_PATH = 'observers' as const
export const OBSERVERS_ABS_PATH =
  `${CD_ABS_PATH}/${OBSERVERS_REL_PATH}` as const
export const SENTINELS_REL_PATH = 'sentinels' as const
export const SENTINELS_ABS_PATH =
  `${CD_ABS_PATH}/${SENTINELS_REL_PATH}` as const
export const SENTINELS_RUNS_REL_PATH = 'runs' as const
export const SENTINELS_RUNS_JOBS_REL_PATH = 'jobs' as const
export const SENTINELS_RUNS_JOBS_OUTPUT_REL_PATH = 'output' as const
export const SENTINELS_RUNS_JOBS_K8S_JOB_REL_PATH = 'job' as const
export const SENTINELS_PARAM_SENTINEL_ID = 'id' as const
export const SENTINELS_RUNS_PARAM_RUN_ID = 'runId' as const
export const SENTINELS_RUNS_JOBS_PARAM_JOB_ID = 'jobId' as const

export const getSentinelAbsPath = (id: string) => `${SENTINELS_ABS_PATH}/${id}`

export const getSentinelRunAbsPath = ({
  sentinelId,
  runId,
}: {
  sentinelId: string
  runId: string
}) => `${getSentinelAbsPath(sentinelId)}/${SENTINELS_RUNS_REL_PATH}/${runId}`

export const getSentinelRunJobAbsPath = ({
  sentinelId,
  runId,
  jobId,
}: {
  sentinelId: string
  runId: string
  jobId: string
}) =>
  `${getSentinelRunAbsPath({ sentinelId, runId })}/${SENTINELS_RUNS_JOBS_REL_PATH}/${jobId}`

export const PROVIDERS_REL_PATH = 'providers' as const
export const REPOS_REL_PATH = 'repos' as const
export const CD_DEFAULT_REL_PATH = CLUSTERS_REL_PATH
export const CD_DEFAULT_ABS_PATH =
  `${CD_ABS_PATH}/${CD_DEFAULT_REL_PATH}` as const

export const CLUSTER_PARAM_ID = `clusterId` as const
export const CLUSTER_REL_PATH =
  `${CLUSTERS_REL_PATH}/:${CLUSTER_PARAM_ID}` as const
export const CLUSTER_ABS_PATH = `${CD_ABS_PATH}/${CLUSTER_REL_PATH}` as const
export const CLUSTER_SERVICES_PATH = 'services' as const
export const CLUSTER_METRICS_PATH = 'metrics' as const
export const CLUSTER_DETAILS_PATH = 'details' as const
export const CLUSTER_NETWORK_PATH = 'network' as const
export const CLUSTER_NODES_PATH = 'nodes' as const
export const CLUSTER_INSIGHTS_PATH = 'insights' as const
export const CLUSTER_INSIGHTS_COMPONENTS_PATH = 'components' as const
export const CLUSTER_METADATA_PATH = 'metadata' as const
export const CLUSTER_ADDONS_REL_PATH = 'addons' as const
export const CLUSTER_ALL_ADDONS_REL_PATH = 'all' as const
export const CLUSTER_CLOUD_ADDONS_REL_PATH = 'cloud' as const
export const CLUSTER_ADDONS_COMPATIBILITY_PATH = 'compatibility' as const
export const CLUSTER_ADDONS_RELEASES_PATH = 'releases' as const
export const CLUSTER_ADDONS_PARAM_ID = 'addOnId' as const
export const CLUSTER_PRS_REL_PATH = 'prs' as const
export const CLUSTER_VCLUSTERS_REL_PATH = 'vclusters' as const
export const CLUSTER_LOGS_PATH = 'logs' as const
export const CLUSTER_ALERTS_REL_PATH = 'alerts' as const
export const CLUSTER_UPGRADES_REL_PATH = 'upgrades' as const
export const SERVICE_SETTINGS_GIT_REL_PATH = 'git' as const
export const SERVICE_SETTINGS_HELM_REL_PATH = 'helm' as const
export const SERVICE_SETTINGS_SECRETS_REL_PATH = 'secrets' as const
export const SERVICE_SETTINGS_REVISIONS_REL_PATH = 'revisions' as const
export const SERVICE_SETTINGS_DEPENDENCIES_REL_PATH = 'dependencies' as const
export const SERVICE_SETTINGS_STACK_IMPORTS_REL_PATH = 'stack-imports' as const
export const SERVICE_SETTINGS_CONTEXTS_REL_PATH = 'contexts' as const
export const NODE_PARAM_NAME = 'name' as const
export const NODE_PARAM_CLUSTER = 'clusterId' as const

export const SERVICE_PARAM_ID = 'serviceId' as const
export const SERVICE_PARAM_CLUSTER_ID = 'clusterId' as const
export const CD_SERVICE_REL_PATH = getServiceDetailsPath({
  isRelative: true,
  clusterId: `:${SERVICE_PARAM_CLUSTER_ID}`,
  serviceId: `:${SERVICE_PARAM_ID}`,
})
export const CD_SERVICE_PATH_MATCHER_ABS =
  `${CLUSTER_ABS_PATH}/${SERVICES_REL_PATH}/:${SERVICE_PARAM_ID}` as const
export const FLOW_SERVICE_PATH_MATCHER_ABS =
  `${FLOW_ABS_PATH}/${SERVICES_REL_PATH}/:${SERVICE_PARAM_ID}` as const

export const SERVICE_COMPONENTS_PATH = 'components'
export const SERVICE_PRS_PATH = 'prs'

export const SERVICE_OBSERVABILITY_REL_PATH = 'observability' as const
export const SERVICE_MONITORS_REL_PATH = 'monitors' as const
export const SERVICE_MONITOR_PARAM_ID = 'monitorId' as const

export const COMPONENT_PARAM_ID = `componentId` as const
export const CD_SERVICE_COMPONENT_PATH_MATCHER_ABS = `${CD_SERVICE_PATH_MATCHER_ABS}/${SERVICE_COMPONENTS_PATH}/:${COMPONENT_PARAM_ID}`
export const FLOW_SERVICE_COMPONENT_PATH_MATCHER_ABS = `${FLOW_SERVICE_PATH_MATCHER_ABS}/${SERVICE_COMPONENTS_PATH}/:${COMPONENT_PARAM_ID}`

export const GLOBAL_SERVICES_REL_PATH = 'globalservices'
export const GLOBAL_SERVICE_PARAM_ID = 'globalServiceId' as const
export const GLOBAL_SERVICE_INFO_PATH = 'info' as const
export const GLOBAL_SERVICE_SERVICES_PATH = 'services' as const

export const PODS_REL_PATH = 'pods' as const
export const POD_PARAM_NAME = 'name' as const
export const POD_PARAM_NAMESPACE = 'namespace' as const
export const POD_PARAM_CLUSTER = 'clusterId' as const

export const ALERT_INSIGHT_REL_PATH =
  `${CLUSTER_ALERTS_REL_PATH}/insight/:insightId` as const

export function getClusterDetailsPath({
  clusterId,
  isRelative = false,
}: {
  clusterId?: Nullable<string>
  isRelative?: boolean
}) {
  return `${
    isRelative ? '' : `${CD_ABS_PATH}/`
  }${CLUSTERS_REL_PATH}/${clusterId}`
}

export function getServiceDetailsPath({
  clusterId,
  serviceId,
  flowIdOrName,
  isRelative = false,
}: Parameters<typeof getClusterDetailsPath>[0] & {
  serviceId: Nullable<string>
  flowIdOrName?: Nullable<string>
}) {
  return `${
    flowIdOrName
      ? getFlowDetailsPath({ flowIdOrName })
      : getClusterDetailsPath({ clusterId, isRelative })
  }/${SERVICES_REL_PATH}/${encodeSlashes(serviceId || '')}`
}

export function getServiceSettingsPath({
  subTab,
  ...props
}: Parameters<typeof getServiceDetailsPath>[0] & {
  subTab: string
}) {
  return `${getServiceDetailsPath({ ...props })}/settings/${subTab}`
}

export function getGlobalServiceDetailsPath({
  serviceId,
}: {
  serviceId: string | null | undefined
}) {
  return `${CD_ABS_PATH}/${GLOBAL_SERVICES_REL_PATH}/${encodeSlashes(
    serviceId || ''
  )}`
}

export function getClusterAddOnDetailsPath({
  clusterId,
  addOnId,
  isCloudAddon = false,
  isRelative = false,
}: Parameters<typeof getClusterDetailsPath>[0] & {
  addOnId: string | null | undefined
  isCloudAddon?: boolean
}) {
  return `${getClusterDetailsPath({
    clusterId,
    isRelative,
  })}/${CLUSTER_ADDONS_REL_PATH}/${isCloudAddon ? CLUSTER_CLOUD_ADDONS_REL_PATH : CLUSTER_ALL_ADDONS_REL_PATH}/${encodeSlashes(addOnId || '')}`
}

export function getServiceComponentPath({
  componentId,
  ...props
}: Parameters<typeof getServiceDetailsPath>[0] & {
  componentId: string | null | undefined
}) {
  return `${getServiceDetailsPath({
    ...props,
  })}/${SERVICE_COMPONENTS_PATH}/${componentId}`
}

export function getPodDetailsPath({
  type = 'cluster',
  clusterId,
  serviceId,
  flowIdOrName,
  agentRunId,
  name,
  namespace,
  isRelative = false,
}: {
  type: 'cluster' | 'service' | 'flow' | 'agent-run'
  clusterId?: Nullable<string>
  serviceId?: Nullable<string>
  flowIdOrName?: Nullable<string>
  agentRunId?: Nullable<string>
  name?: Nullable<string>
  namespace?: Nullable<string>
  isRelative?: boolean
}) {
  let path = ''
  switch (type) {
    case 'cluster':
      path = `${getClusterDetailsPath({ clusterId, isRelative })}`
      break
    case 'service':
      path = getServiceDetailsPath({
        clusterId,
        serviceId,
        isRelative,
      })
      break
    case 'flow':
      path = getServiceDetailsPath({
        serviceId,
        flowIdOrName,
        isRelative,
      })
      break
    case 'agent-run':
      path = getAgentRunAbsPath({ agentRunId })
      break
  }

  path += `/${PODS_REL_PATH}`

  if (namespace) {
    path += `/${namespace}`
  }

  if (name) {
    path += `/${name}`
  }

  return path
}
