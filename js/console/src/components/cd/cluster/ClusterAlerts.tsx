import { POLL_INTERVAL } from 'components/cluster/constants'
import { AlertQueryParamFlyover } from 'components/utils/alerts/AlertQueryParamFlyover'
import { AlertsTable } from 'components/utils/alerts/AlertsTable'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { ClusterAlertsDocument } from 'generated/graphql-documents'
import { useMemo } from 'react'
import { mapExistingNodes } from 'utils/graphql'
import { useClusterContext } from './Cluster'

export function ClusterAlerts() {
  const { cluster } = useClusterContext()
  const { data, loading, error, pageInfo, fetchNextPage, setVirtualSlice } =
    useFetchPaginatedData(
      {
        pollInterval: POLL_INTERVAL,
        query: ClusterAlertsDocument,
        keyPath: ['cluster', 'alerts'],
      },
      { clusterId: cluster?.id ?? '' }
    )
  const alerts = useMemo(
    () => mapExistingNodes(data?.cluster?.alerts),
    [data?.cluster?.alerts]
  )

  return (
    <>
      <AlertsTable
        alerts={alerts}
        loading={!data && loading}
        error={error}
        hasNextPage={pageInfo?.hasNextPage}
        fetchNextPage={fetchNextPage}
        setVirtualSlice={setVirtualSlice}
      />
      <AlertQueryParamFlyover />
    </>
  )
}
