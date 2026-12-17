import { Button, EmptyState } from '@pluralsh/design-system'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { useAlertQuery } from 'generated/graphql'
import { Link, Navigate, useParams } from 'react-router-dom'
import { ALERT_PARAM_ID, getAlertParentPath } from 'routes/alertRoutesConsts'
import { toHttpURL } from 'utils/url'

// Target of the links in alert notifications. Alerts have no page of their
// own, so this sends the user to the alerts view of the alert's parent with
// the alert opened.
export function AlertRedirect() {
  const alertId = useParams()[ALERT_PARAM_ID] ?? ''
  const { data, loading, error } = useAlertQuery({
    variables: { id: alertId },
    skip: !alertId,
    fetchPolicy: 'network-only',
  })
  const alert = data?.alert

  if (loading && !alert) return <LoadingIndicator />

  // the API returns the same error for a missing alert and one the user
  // can't read, so the message covers both
  if (error || !alert)
    return (
      <EmptyState
        message="Alert not found"
        description="This alert doesn't exist anymore, or you don't have access to it."
      >
        <HomeButton />
      </EmptyState>
    )

  const path = getAlertParentPath(alert)

  if (path)
    return (
      <Navigate
        replace
        to={path}
      />
    )

  const sourceUrl = toHttpURL(alert.url)

  return (
    <EmptyState
      message={alert.title || 'Alert'}
      description="This alert isn't attached to a workbench, service, flow or cluster you have access to, so there's no page to show it on."
    >
      {sourceUrl ? (
        <Button
          as="a"
          href={sourceUrl}
          target="_blank"
          rel="noopener noreferrer"
        >
          View in source
        </Button>
      ) : (
        <HomeButton />
      )}
    </EmptyState>
  )
}

function HomeButton() {
  return (
    <Button
      as={Link}
      to="/"
    >
      Go home
    </Button>
  )
}
