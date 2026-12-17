import { POLL_INTERVAL } from 'components/cluster/constants'
import { ServiceAlertsDocument } from 'generated/graphql-documents'

import { AlertQueryParamFlyover } from 'components/utils/alerts/AlertQueryParamFlyover'
import { AlertsTable } from 'components/utils/alerts/AlertsTable'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { useMemo } from 'react'
import { mapExistingNodes } from 'utils/graphql'
import { useServiceContext } from './ServiceDetailsContext'

export function ServiceAlerts() {
  const { service, isLoading: serviceLoading } = useServiceContext()

  const { data, loading, error, pageInfo, fetchNextPage, setVirtualSlice } =
    useFetchPaginatedData(
      {
        pollInterval: POLL_INTERVAL,
        query: ServiceAlertsDocument,
        keyPath: ['serviceDeployment', 'alerts'],
        skip: !service?.id,
      },
      { serviceId: service?.id ?? '' }
    )
  const isLoading = (!data && loading) || serviceLoading

  const alerts = useMemo(
    () => mapExistingNodes(data?.serviceDeployment?.alerts),
    [data?.serviceDeployment?.alerts]
  )

  return (
    <>
      <AlertsTable
        alerts={alerts}
        loading={isLoading}
        error={error}
        hasNextPage={pageInfo?.hasNextPage}
        fetchNextPage={fetchNextPage}
        setVirtualSlice={setVirtualSlice}
      />
      <AlertQueryParamFlyover />
    </>
  )
}
