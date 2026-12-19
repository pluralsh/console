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

export const getAlertAbsPath = (alertId: Nullable<string>) =>
  `${ALERTS_ABS_PATH}/${alertId ?? ''}`

type AlertParents = {
  workbench?: Nullable<{ id: string; name?: Nullable<string> }>
  serviceDeployment?: Nullable<{
    id: string
    name?: Nullable<string>
    cluster?: Nullable<{ id: string }>
  }>
  flow?: Nullable<{ id: string; name?: Nullable<string> }>
  cluster?: Nullable<{ id: string; name?: Nullable<string> }>
  // the parents the current user can read, from the API
  readableParents?: Nullable<Nullable<AlertParent>[]>
}

export type AlertParentLink = {
  kind: AlertParent
  name: Nullable<string>
  path: string
}

// The alerts view of the most specific parent of the alert that the user can
// read: workbench, then service, flow and cluster. Null if there's none.
export function getAlertParentLink({
  workbench,
  serviceDeployment,
  flow,
  cluster,
  readableParents,
}: AlertParents): AlertParentLink | null {
  const readable = new Set(readableParents)

  if (workbench?.id && readable.has(AlertParent.Workbench))
    return {
      kind: AlertParent.Workbench,
      name: workbench.name,
      path: `${getWorkbenchAbsPath(workbench.id)}/${WORKBENCHES_ALERTS_REL_PATH}`,
    }

  if (
    serviceDeployment?.id &&
    serviceDeployment.cluster?.id &&
    readable.has(AlertParent.Service)
  )
    return {
      kind: AlertParent.Service,
      name: serviceDeployment.name,
      path: `${getServiceDetailsPath({
        clusterId: serviceDeployment.cluster.id,
        serviceId: serviceDeployment.id,
      })}/${SERVICE_OBSERVABILITY_REL_PATH}/alerts`,
    }

  if (flow?.id && readable.has(AlertParent.Flow))
    return {
      kind: AlertParent.Flow,
      name: flow.name,
      path: `${getFlowDetailsPath({ flowIdOrName: flow.id })}/alerts`,
    }

  if (cluster?.id && readable.has(AlertParent.Cluster))
    return {
      kind: AlertParent.Cluster,
      name: cluster.name,
      path: `${getClusterDetailsPath({ clusterId: cluster.id })}/${CLUSTER_ALERTS_REL_PATH}`,
    }

  return null
}
