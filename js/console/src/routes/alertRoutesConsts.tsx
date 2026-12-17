import { AlertParent } from 'generated/graphql'
import {
  CLUSTER_ALERTS_REL_PATH,
  getClusterDetailsPath,
  getServiceDetailsPath,
  SERVICE_OBSERVABILITY_REL_PATH,
} from './cdRoutesConsts'
import { getFlowDetailsPath } from './flowRoutesConsts'
import {
  getWorkbenchAbsPath,
  WORKBENCHES_ALERTS_REL_PATH,
} from './workbenchesRoutesConsts'

// links in alert notifications (email, Slack, Teams) point here
export const ALERTS_ABS_PATH = '/alerts'
export const ALERT_PARAM_ID = 'alertId'
export const ALERT_ABS_PATH = `${ALERTS_ABS_PATH}/:${ALERT_PARAM_ID}`

// set on a parent's alerts view to open that alert's details
export const ALERT_QUERY_PARAM = 'alert'

type AlertParents = {
  id: string
  workbench?: Nullable<{ id: string }>
  serviceDeployment?: Nullable<{
    id: string
    cluster?: Nullable<{ id: string }>
  }>
  flow?: Nullable<{ id: string }>
  cluster?: Nullable<{ id: string }>
  // the parents the current user can read, from the API
  readableParents?: Nullable<Nullable<AlertParent>[]>
}

// The alerts view of the most specific parent of the alert that the user can
// read, with the alert selected. Null if no such parent has an alerts view.
export function getAlertParentPath(alert: AlertParents): string | null {
  const parentPath = getAlertParentAlertsPath(alert)

  if (!parentPath) return null

  const params = new URLSearchParams({ [ALERT_QUERY_PARAM]: alert.id })

  return `${parentPath}?${params}`
}

function getAlertParentAlertsPath({
  workbench,
  serviceDeployment,
  flow,
  cluster,
  readableParents,
}: AlertParents): string | null {
  const readable = new Set(readableParents)

  if (workbench?.id && readable.has(AlertParent.Workbench))
    return `${getWorkbenchAbsPath(workbench.id)}/${WORKBENCHES_ALERTS_REL_PATH}`

  if (
    serviceDeployment?.id &&
    serviceDeployment.cluster?.id &&
    readable.has(AlertParent.Service)
  )
    return `${getServiceDetailsPath({
      clusterId: serviceDeployment.cluster.id,
      serviceId: serviceDeployment.id,
    })}/${SERVICE_OBSERVABILITY_REL_PATH}/alerts`

  if (flow?.id && readable.has(AlertParent.Flow))
    return `${getFlowDetailsPath({ flowIdOrName: flow.id })}/alerts`

  if (cluster?.id && readable.has(AlertParent.Cluster))
    return `${getClusterDetailsPath({ clusterId: cluster.id })}/${CLUSTER_ALERTS_REL_PATH}`

  return null
}
