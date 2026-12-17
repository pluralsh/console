import { WorkbenchAlertFlyover } from 'components/workbenches/workbench/WorkbenchAlertFlyover'
import { useAlertQuery } from 'generated/graphql'
import { useSearchParams } from 'react-router-dom'
import { ALERT_QUERY_PARAM } from 'routes/alertRoutesConsts'

// Opens the alert named by the `?alert=<id>` query param in a flyover, so
// alert links work whether or not the alert is in the loaded page of the list
// (or matches its filters). Closing it drops the param.
export function AlertQueryParamFlyover() {
  const [searchParams, setSearchParams] = useSearchParams()
  const alertId = searchParams.get(ALERT_QUERY_PARAM)
  const { data } = useAlertQuery({
    variables: { id: alertId ?? '' },
    skip: !alertId,
  })
  // ignore a stale result while the param changes or after it's dropped
  const alert = alertId && data?.alert?.id === alertId ? data.alert : null

  return (
    <WorkbenchAlertFlyover
      alert={alert}
      workbenchId={alert?.workbench?.id ?? ''}
      onClose={() =>
        setSearchParams(
          (params) => {
            params.delete(ALERT_QUERY_PARAM)

            return params
          },
          { replace: true }
        )
      }
    />
  )
}
