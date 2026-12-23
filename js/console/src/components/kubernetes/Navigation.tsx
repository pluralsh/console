import { ApolloError } from '@apollo/client'
import { ReactNode, useCallback, useMemo, useState } from 'react'
import { Outlet, useLocation, useNavigate, useParams } from 'react-router-dom'

import {
  AUDIT_REL_PATH,
  CLUSTER_REL_PATH,
  CONFIGURATION_REL_PATH,
  CUSTOM_RESOURCES_REL_PATH,
  getKubernetesAbsPath,
  LOGS_REL_PATH,
  METRICS_REL_PATH,
  NETWORK_REL_PATH,
  RBAC_REL_PATH,
  replaceKubernetesClusterId,
  STORAGE_REL_PATH,
  WORKLOADS_REL_PATH,
} from '../../routes/kubernetesRoutesConsts'
import { PageHeaderContext } from '../cd/ContinuousDeployment'
import {
  useLogsEnabled,
  useMetricsEnabled,
} from '../contexts/DeploymentSettingsContext'
import ClusterSelector from '../cd/utils/ClusterSelector'
import {
  PageContentSC,
  PageSidebarFooterSC,
  PageSidebarHeaderSC,
  PageSidebarSC,
  PageWithSidebar,
} from '../layout/PageLayout'
import { PageToolbar } from '../layout/PageToolbar'
import { PageSidebarNav } from '../layout/PageSidebarNav'
import { Directory } from '../layout/SideNavEntries'

import { GqlError } from '../utils/Alert'

import {
  ClusterTemporaryCredentialsButton,
  useHasRequestableTemporaryCredentials,
} from '../temporary-credentials/ClusterTemporaryCredentials'
import { useCluster } from './Cluster'
import { DataSelectInputs, useDataSelect } from './common/DataSelect'

export const NAMESPACE_PARAM = 'namespace'
// sections without the namespace select
const UNFILTERED_SECTIONS = [METRICS_REL_PATH, LOGS_REL_PATH, AUDIT_REL_PATH]
export const FILTER_PARAM = 'filter'
export { LAST_SELECTED_CLUSTER_KEY } from './clusterSelection'

// The query a sidebar section link carries: the namespace, into the sections
// that filter by it. Otherwise a section change drops it and the namespace
// select writes it back mid-navigation, which could supersede the section's
// redirect to its first tab and leave its page blank. Not the name filter,
// which a section change clears
export function useSectionLinkSearch() {
  const { namespace } = useDataSelect()
  return useCallback(
    ({ path }: { path: string }) =>
      namespace && !UNFILTERED_SECTIONS.includes(path)
        ? `?${new URLSearchParams({ [NAMESPACE_PARAM]: namespace })}`
        : '',
    [namespace]
  )
}

export default function Navigation({ error }: { error?: ApolloError }) {
  const navigate = useNavigate()
  const { pathname } = useLocation()
  const { clusterId = '' } = useParams()
  const metricsEnabled = useMetricsEnabled()
  const logsEnabled = useLogsEnabled()
  const cluster = useCluster()
  const canRequestTemporaryCredentials = useHasRequestableTemporaryCredentials(
    cluster?.id
  )
  const [headerContent, setHeaderContent] = useState<ReactNode>()
  const [headerAction, setHeaderAction] = useState<ReactNode>()
  const pathPrefix = getKubernetesAbsPath(clusterId)
  const isObservabilityPath = [METRICS_REL_PATH, LOGS_REL_PATH].some((path) =>
    pathname.startsWith(`${pathPrefix}/${path}`)
  )
  const showDataSelect =
    !error && !isObservabilityPath && !pathname.includes(AUDIT_REL_PATH)
  const linkSearch = useSectionLinkSearch()

  const directory: Directory = useMemo(
    () => [
      { path: WORKLOADS_REL_PATH, label: 'Workloads' },
      { path: NETWORK_REL_PATH, label: 'Network' },
      { path: STORAGE_REL_PATH, label: 'Storage' },
      { path: CONFIGURATION_REL_PATH, label: 'Configuration' },
      { path: RBAC_REL_PATH, label: 'RBAC' },
      { path: CLUSTER_REL_PATH, label: 'Cluster' },
      { path: METRICS_REL_PATH, label: 'Metrics', enabled: metricsEnabled },
      { path: LOGS_REL_PATH, label: 'Logs', enabled: logsEnabled },
      { path: CUSTOM_RESOURCES_REL_PATH, label: 'Custom resources' },
      { path: AUDIT_REL_PATH, label: 'Audit logs' },
    ],
    [logsEnabled, metricsEnabled]
  )

  const pageHeaderContext = useMemo(
    () => ({ setHeaderContent, setHeaderAction }),
    []
  )

  return (
    <PageWithSidebar
      sidebar={
        <PageSidebarSC>
          <PageSidebarHeaderSC>
            <ClusterSelector
              clusterId={clusterId}
              allowDeselect={false}
              hideTitleContent
              inputProps={{ small: true }}
              onClusterChange={(cluster) => {
                if (!cluster?.id || cluster.id === clusterId) return

                navigate(
                  replaceKubernetesClusterId(pathname, clusterId, cluster.id)
                )
              }}
            />
          </PageSidebarHeaderSC>
          <PageSidebarNav
            directory={directory}
            pathPrefix={pathPrefix}
            linkSearch={linkSearch}
          />
          {cluster && canRequestTemporaryCredentials && (
            <PageSidebarFooterSC>
              <ClusterTemporaryCredentialsButton cluster={cluster} />
            </PageSidebarFooterSC>
          )}
        </PageSidebarSC>
      }
      toolbar={
        <PageToolbar start={headerContent}>
          {showDataSelect && <DataSelectInputs />}
          {headerAction}
        </PageToolbar>
      }
    >
      <PageContentSC>
        <PageHeaderContext.Provider value={pageHeaderContext}>
          {error ? (
            <GqlError
              header="Cannot load cluster"
              error={error}
            />
          ) : (
            <Outlet />
          )}
        </PageHeaderContext.Provider>
      </PageContentSC>
    </PageWithSidebar>
  )
}
