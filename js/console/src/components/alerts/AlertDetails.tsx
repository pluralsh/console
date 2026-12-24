import {
  Button,
  Card,
  Chip,
  EmptyState,
  Flex,
  Markdown,
  useSetBreadcrumbs,
} from '@pluralsh/design-system'
import { InsightDisplay } from 'components/ai/insights/InsightDisplay'
import { AlertResolutionModal } from 'components/utils/alerts/AlertResolutionModal'
import { alertSeverityToChipSeverity } from 'components/utils/alerts/AlertsTable'
import { getAlertHeading } from 'components/utils/alerts/AlertSourceLink'
import { AlertStateChip } from 'components/utils/alerts/AlertStateChip'
import { GqlError } from 'components/utils/Alert'
import { ResponsivePageFullWidth } from 'components/utils/layout/ResponsivePageFullWidth'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { WorkbenchEmptyState } from 'components/workbenches/common/WorkbenchEmptyState'
import { WorkbenchViewJobChip } from 'components/workbenches/common/WorkbenchViewJobChip'
import {
  CHART_HEIGHT_PX,
  metricsToThresholdPoints,
  ThresholdLineChart,
} from 'components/workbenches/workbench/monitoring/ThresholdLineChart'
import { AlertInformation } from 'components/workbenches/workbench/WorkbenchAlertsDetails'
import {
  AlertDetailsFragment,
  AlertParent,
  useAlertQuery,
} from 'generated/graphql'
import { isEmpty, upperFirst } from 'lodash'
import { useMemo, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import {
  ALERT_PARAM_ID,
  getAlertAbsPath,
  getAlertParentLink,
} from 'routes/alertRoutesConsts'
import styled from 'styled-components'

// alerts have no subscription, and monitors re-evaluate on a schedule anyway
const ALERT_POLL_INTERVAL = 30_000

const PARENT_KIND_LABELS: Record<AlertParent, string> = {
  [AlertParent.Workbench]: 'workbench',
  [AlertParent.Service]: 'service',
  [AlertParent.Flow]: 'flow',
  [AlertParent.Cluster]: 'cluster',
  [AlertParent.Project]: 'project',
}

// Standalone page for a single alert, the target of alert notification links.
export function AlertDetails() {
  const alertId = useParams()[ALERT_PARAM_ID] ?? ''
  const { data, loading, error, refetch } = useAlertQuery({
    variables: { id: alertId },
    skip: !alertId,
    fetchPolicy: 'cache-and-network',
    pollInterval: ALERT_POLL_INTERVAL,
  })
  const alert = data?.alert

  useSetBreadcrumbs(
    useMemo(
      () => [
        { label: 'alerts' },
        {
          label: (alert && getAlertHeading(alert)) || alertId,
          url: getAlertAbsPath(alertId),
        },
      ],
      [alert, alertId]
    )
  )

  if (!alert && loading) return <LoadingIndicator />

  // the API returns the same error for a missing alert and one the user
  // can't read, so the message covers both
  if (!alert)
    return (
      <EmptyState
        message="Alert not found"
        description="This alert doesn't exist anymore, or you don't have access to it."
      >
        <Button
          as={Link}
          to="/"
        >
          Go home
        </Button>
      </EmptyState>
    )

  return (
    <ResponsivePageFullWidth scrollable>
      <PageSC>
        {error && <GqlError error={error} />}
        <AlertHeader
          alert={alert}
          onResolutionChange={refetch}
        />
        <ColumnsSC>
          <ColumnSC>
            <AlertTimeseries alert={alert} />
            <AlertResolution resolution={alert.resolution?.resolution} />
            <AlertInformation
              alert={alert}
              standalone
            />
          </ColumnSC>
          {alert.insight && (
            <InsightColumnSC>
              <InsightDisplay
                insight={alert.insight}
                kind="alert"
                loading={false}
              />
            </InsightColumnSC>
          )}
        </ColumnsSC>
      </PageSC>
    </ResponsivePageFullWidth>
  )
}

function AlertHeader({
  alert,
  onResolutionChange,
}: {
  alert: AlertDetailsFragment
  onResolutionChange: () => void
}) {
  const [resolutionOpen, setResolutionOpen] = useState(false)
  const parentLink = getAlertParentLink(alert)
  const job = alert.workbenchJob

  return (
    <HeaderSC>
      <Flex
        direction="column"
        gap="xsmall"
        minWidth={0}
      >
        <TitleSC>{getAlertHeading(alert) || 'Alert'}</TitleSC>
        <Flex gap="small">
          <AlertStateChip state={alert.state} />
          <Chip
            size="small"
            severity={alertSeverityToChipSeverity[alert.severity]}
          >
            {upperFirst(alert.severity.toLowerCase())}
          </Chip>
        </Flex>
      </Flex>
      <Flex
        gap="small"
        align="center"
        wrap="wrap"
        justify="flex-end"
      >
        {job && alert.workbench?.id && (
          <WorkbenchViewJobChip
            workbenchId={alert.workbench.id}
            jobId={job.id}
            status={job.status}
          />
        )}
        <Button
          secondary
          onClick={() => setResolutionOpen(true)}
        >
          {alert.resolution ? 'View resolution' : 'Mark as resolved'}
        </Button>
        {parentLink && (
          <Button
            as={Link}
            to={parentLink.path}
          >
            View in {PARENT_KIND_LABELS[parentLink.kind]}
            {parentLink.name ? ` ${parentLink.name}` : ''}
          </Button>
        )}
      </Flex>
      <AlertResolutionModal
        // remount so it starts from the latest saved resolution
        key={`${resolutionOpen}`}
        open={resolutionOpen}
        onClose={() => {
          setResolutionOpen(false)
          onResolutionChange()
        }}
        initialResolution={alert.resolution}
        alertId={alert.id}
      />
    </HeaderSC>
  )
}

function AlertTimeseries({ alert }: { alert: AlertDetailsFragment }) {
  const threshold = alert.timeseries?.threshold
  const points = useMemo(
    () => metricsToThresholdPoints(alert.timeseries?.metrics),
    [alert.timeseries?.metrics]
  )

  // only monitor alerts record the series they fired on
  if (threshold == null && isEmpty(points)) return null

  return (
    <Card
      header={{ content: 'Timeseries' }}
      css={{ overflow: 'hidden' }}
    >
      <ChartSC>
        {threshold == null || isEmpty(points) ? (
          <WorkbenchEmptyState
            variant="plain"
            inset={false}
            message="No timeseries data"
            description="No metric data was recorded when this alert was evaluated."
          />
        ) : (
          <ThresholdLineChart
            id="Value"
            points={points}
            threshold={threshold}
          />
        )}
      </ChartSC>
    </Card>
  )
}

function AlertResolution({ resolution }: { resolution: Nullable<string> }) {
  if (!resolution) return null

  return (
    <Card header={{ content: 'Resolution' }}>
      <ResolutionBodySC>
        <Markdown text={resolution} />
      </ResolutionBodySC>
    </Card>
  )
}

const PageSC = styled.div(({ theme }) => ({
  display: 'flex',
  // keep labels and values close together on wide screens
  width: '100%',
  maxWidth: 1400,
  flexDirection: 'column',
  gap: theme.spacing.large,
  paddingBottom: theme.spacing.large,
}))

const HeaderSC = styled.div(({ theme }) => ({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'flex-start',
  gap: theme.spacing.large,
}))

const TitleSC = styled.h1(({ theme }) => ({
  ...theme.partials.text.title2,
  margin: 0,
  color: theme.colors.text,
  overflowWrap: 'anywhere',
}))

const ColumnsSC = styled.div(({ theme }) => ({
  display: 'flex',
  gap: theme.spacing.large,
  alignItems: 'flex-start',
  flexWrap: 'wrap',
}))

const ColumnSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  flex: '2 1 480px',
  minWidth: 0,
}))

const InsightColumnSC = styled.div({
  display: 'flex',
  flex: '1 1 360px',
  minWidth: 0,
})

const ChartSC = styled.div(({ theme }) => ({
  height: CHART_HEIGHT_PX,
  padding: theme.spacing.medium,
}))

const ResolutionBodySC = styled.div(({ theme }) => ({
  padding: theme.spacing.medium,
}))
