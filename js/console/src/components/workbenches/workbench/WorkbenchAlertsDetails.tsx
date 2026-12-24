import { Chip } from '@pluralsh/design-system'
import { WorkbenchEmptyState } from 'components/workbenches/common/WorkbenchEmptyState'
import {
  getAlertAnnotations,
  getAlertSummary,
  getAlertTagEntries,
} from 'components/utils/alerts/alertDetails'
import { alertSeverityToChipSeverity } from 'components/utils/alerts/AlertsTable'
import {
  ALERT_SEVERITY_ORDER,
  ALERT_SEVERITY_LABELS,
  AlertSeverityIcon,
} from 'components/utils/alerts/AlertSeverityIcon'
import {
  AlertSourceLink,
  getAlertHeading,
  getAlertName,
  getAlertTitle,
} from 'components/utils/alerts/AlertSourceLink'
import {
  AlertStateIcon,
  alertStateLabel,
} from 'components/utils/alerts/AlertStateChip'
import { GqlError } from 'components/utils/Alert'
import { TRUNCATE } from 'components/utils/truncate'
import {
  BoardEmptyList,
  EmptyListState,
  LoadMoreSentinel,
} from 'components/workbenches/common/WorkbenchBoard'
import {
  DetailsPanelToggle,
  DetailsColumnSC,
  DetailsErrorBanner,
  DetailsField,
  DetailsIconTitleSC,
  DetailsLayoutSC,
  DetailsLinkSC,
  DetailsListAgeSC,
  DetailsListItem,
  DetailsListItemsSC,
  DetailsListSC,
  DetailsListSearchSC,
  DetailsPanelBodySC,
  DetailsPanelHeader,
  DetailsStatusGutter,
  DetailsTabBodySC,
  DetailsTabs,
  DetailsTitleSC,
  getJobGutterStatus,
  useDetailsViewState,
} from 'components/workbenches/common/WorkbenchDetailsView'
import { WorkbenchJobPrIcon } from 'components/workbenches/common/WorkbenchJobPrIcon'
import { WorkbenchSearchInput } from 'components/workbenches/common/WorkbenchSearchInput'
import { WorkbenchViewJobChip } from 'components/workbenches/common/WorkbenchViewJobChip'
import {
  WorkbenchAlertFragment,
  AlertSeverity,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { isEmpty } from 'lodash'
import { ReactNode, useState } from 'react'
import { Link } from 'react-router-dom'
import { getServiceDetailsPath } from 'routes/cdRoutesConsts'
import styled from 'styled-components'
import { formatDateTime, formatShortAge } from 'utils/datetime'
import { humanizeObservabilityWebhookType } from 'utils/webhookLabels'
import { WorkbenchJobResultContent } from './job/WorkbenchJobResult'
import {
  allAlertSeveritiesSelected,
  toggleAlertSeverityChip,
} from './workbenchAlertsDisplay'
import {
  ExpandablePrompt,
  usePolledWorkbenchJob,
} from './WorkbenchJobConclusionPanel'

type AlertDetailsTab = 'Annotations' | 'Tags' | 'All information'

const ALERT_DETAILS_TABS: AlertDetailsTab[] = [
  'Annotations',
  'Tags',
  'All information',
]

// Alerts details view: the alert list (page sidebar) and the alert panels.
export function useWorkbenchAlertsDetails({
  alerts,
  loading,
  fetchingMore,
  hasNextPage,
  fetchNextPage,
  workbenchId,
  searchString,
  onSearchChange,
  severities,
  severityCounts,
  onSeveritiesChange,
  active,
  emptyState,
}: {
  alerts: WorkbenchAlertFragment[]
  // first load only (spinner); later fetches don't blank the view
  loading: boolean
  // a page or poll in flight, to pace loading more
  fetchingMore: boolean
  hasNextPage: boolean
  fetchNextPage: () => void
  workbenchId: string
  searchString: string
  onSearchChange: (value: string) => void
  // the display severity filter, applied server-side
  severities: AlertSeverity[]
  // workbench-wide counts per severity
  severityCounts: Partial<Record<AlertSeverity, number>>
  onSeveritiesChange: (severities: AlertSeverity[]) => void
  // the details view is shown
  active: boolean
  emptyState: EmptyListState
}) {
  const severityFiltered = !allAlertSeveritiesSelected(severities)
  const shownSeverities = ALERT_SEVERITY_ORDER.filter(
    (severity) => severityCounts[severity]
  )
  const { selected, setSelectedId, detailsOpen, setDetailsOpen } =
    useDetailsViewState(alerts)

  // the view isn't shown: skip building the list and panels for every item
  if (!active) return { sidebar: null, content: null }

  const sidebar = (
    <DetailsListSC>
      <DetailsListSearchSC>
        <WorkbenchSearchInput
          size="small"
          value={searchString}
          onChange={onSearchChange}
          placeholder="Search alerts"
        />
      </DetailsListSearchSC>
      {!isEmpty(shownSeverities) && (
        <DetailsListSearchSC>
          <SeverityChipsSC>
            {shownSeverities.map((severity) => (
              <Chip
                key={severity}
                clickable
                size="small"
                fillLevel={2}
                severity={alertSeverityToChipSeverity[severity]}
                inactive={severityFiltered && !severities.includes(severity)}
                aria-pressed={severityFiltered && severities.includes(severity)}
                onClick={() =>
                  onSeveritiesChange(
                    toggleAlertSeverityChip(severities, severity)
                  )
                }
              >
                {ALERT_SEVERITY_LABELS[severity]} ({severityCounts[severity]})
              </Chip>
            ))}
          </SeverityChipsSC>
        </DetailsListSearchSC>
      )}
      <DetailsListItemsSC>
        {isEmpty(alerts) && (
          <BoardEmptyList
            noun="alerts"
            loading={loading}
            emptyState={emptyState}
            sidebar
          />
        )}
        {alerts.map((alert) => (
          <DetailsListItem
            key={alert.id}
            selected={alert.id === selected?.id}
            onSelect={() => setSelectedId(alert.id)}
            gutter={
              <DetailsStatusGutter
                status={getJobGutterStatus(alert.workbenchJob?.status)}
              />
            }
            title={
              <DetailsIconTitleSC>
                <AlertSeverityIcon severity={alert.severity} />
                <span>{getAlertTitle(alert)}</span>
              </DetailsIconTitleSC>
            }
            end={
              <>
                <WorkbenchJobPrIcon
                  pullRequests={alert.workbenchJob?.pullRequests}
                />
                <AlertStateIcon state={alert.state} />
                <DetailsListAgeSC>
                  {formatShortAge(alert.updatedAt)}
                </DetailsListAgeSC>
              </>
            }
          />
        ))}
        <LoadMoreSentinel
          fetchingMore={fetchingMore}
          hasNextPage={hasNextPage}
          fetchNextPage={fetchNextPage}
        />
      </DetailsListItemsSC>
    </DetailsListSC>
  )

  const content = !selected ? (
    !loading && (
      <BoardEmptyList
        noun="alerts"
        loading={false}
        emptyState={emptyState}
      />
    )
  ) : (
    <DetailsLayoutSC $panelCount={detailsOpen ? 2 : 1}>
      {selected && (
        <AlertConclusionPanel
          key={`conclusion-${selected.id}`}
          alert={selected}
          workbenchId={workbenchId}
          headerActions={
            !detailsOpen && (
              <DetailsPanelToggle
                expand
                label="Show alert details"
                onClick={() => setDetailsOpen(true)}
              />
            )
          }
        />
      )}
      {selected && detailsOpen && (
        <AlertDetailsPanel
          key={`details-${selected.id}`}
          alert={selected}
          onCollapse={() => setDetailsOpen(false)}
        />
      )}
    </DetailsLayoutSC>
  )

  return { sidebar, content }
}

function AlertConclusionPanel({
  alert,
  workbenchId,
  headerActions,
}: {
  alert: WorkbenchAlertFragment
  workbenchId: string
  headerActions?: ReactNode
}) {
  const job = alert.workbenchJob
  const viewJobLink = job && (
    <WorkbenchViewJobChip
      workbenchId={workbenchId}
      jobId={job.id}
      status={job.status}
    />
  )
  return (
    <DetailsColumnSC>
      <DetailsPanelHeader title="Conclusion">
        {viewJobLink}
        {headerActions}
      </DetailsPanelHeader>
      <DetailsPanelBodySC>
        {job?.status === WorkbenchJobStatus.Failed && (
          <DetailsErrorBanner action={viewJobLink}>
            Workbench job reported an error.
            {job.error ? ` ${job.error}` : ''}
          </DetailsErrorBanner>
        )}
        <DetailsTitleSC>{getAlertHeading(alert)}</DetailsTitleSC>
        <AlertInformation alert={alert} />
        {job && (
          <AlertJobResult
            jobId={job.id}
            jobStatus={job.status}
          />
        )}
      </DetailsPanelBodySC>
    </DetailsColumnSC>
  )
}

// Alert title, summary fields, annotations and tags; shared by the details
// view and the board's quick view.
// `standalone` is for the alert page, where the summary is already the page
// heading: it drops the repeated summary, keeps annotation values next to
// their labels and adds the fingerprint/updated/message section.
export function AlertInformation({
  alert,
  standalone = false,
}: {
  alert: WorkbenchAlertFragment
  standalone?: boolean
}) {
  const heading = standalone ? getAlertHeading(alert) : null
  const summary = standalone ? null : getAlertSummary(alert)
  // on the alert page, don't repeat the heading as the title or summary
  const title = alert.title !== heading ? alert.title : null
  const annotations = getAlertAnnotations(alert).filter(
    ([key, value]) => !(standalone && key === 'summary' && value === heading)
  )
  const service = alert.serviceDeployment

  return (
    <>
      {title && (
        <ExpandablePrompt
          plainText
          prompt={title}
        />
      )}
      {(summary ||
        service ||
        alert.cluster?.name ||
        alert.value ||
        alert.url ||
        alert.silenceUrl) && (
        <SummaryCardSC>
          {summary && (
            <DetailsField
              valueSize="caption"
              label="Alert summary"
            >
              {summary}
            </DetailsField>
          )}
          {service && (
            <DetailsField
              valueSize="caption"
              label="Plural Service"
            >
              {service.cluster?.id ? (
                <DetailsLinkSC
                  as={Link}
                  to={getServiceDetailsPath({
                    clusterId: service.cluster.id,
                    serviceId: service.id,
                  })}
                >
                  {service.name}
                </DetailsLinkSC>
              ) : (
                service.name
              )}
            </DetailsField>
          )}
          {alert.cluster?.name && (
            <DetailsField
              valueSize="caption"
              label="Plural Cluster"
            >
              {alert.cluster.name}
            </DetailsField>
          )}
          {alert.value && (
            <DetailsField
              valueSize="caption"
              label="Value"
            >
              {alert.value}
            </DetailsField>
          )}
          {alert.url && (
            <DetailsField
              valueSize="caption"
              label="Source link"
            >
              <SmallLinkSC>
                <AlertSourceLink alert={alert} />
              </SmallLinkSC>
            </DetailsField>
          )}
          {alert.silenceUrl && (
            <DetailsField
              valueSize="caption"
              label="Silence link"
            >
              <SmallLinkSC>
                <AlertSourceLink
                  alert={{ ...alert, url: alert.silenceUrl }}
                  label={`Silence in ${humanizeObservabilityWebhookType(alert.type)}`}
                />
              </SmallLinkSC>
            </DetailsField>
          )}
        </SummaryCardSC>
      )}
      {standalone && (
        <KeyValueSection
          title="Alert information"
          entries={[
            ['Fingerprint', alert.fingerprint],
            [
              'Updated',
              alert.updatedAt
                ? formatDateTime(alert.updatedAt, 'M/D/YYYY h:mma')
                : null,
            ],
            ['Message', alert.message],
          ]}
        />
      )}
      <KeyValueSection
        title="Annotations"
        entries={annotations}
        valueAlign={standalone ? 'left' : 'right'}
      />
      <KeyValueSection
        title="Tags"
        entries={getAlertTagEntries(alert)}
      />
    </>
  )
}

// Result of the job the alert triggered, under the alert information.
function AlertJobResult({
  jobId,
  jobStatus,
}: {
  jobId: string
  jobStatus: WorkbenchJobStatus
}) {
  const { data, error } = usePolledWorkbenchJob(jobId, jobStatus)
  const job = data?.workbenchJob

  if (error) return <GqlError error={error} />
  if (!job) return null

  return (
    <JobResultSC>
      <WorkbenchJobResultContent job={job} />
    </JobResultSC>
  )
}

function AlertDetailsPanel({
  alert,
  onCollapse,
}: {
  alert: WorkbenchAlertFragment
  onCollapse: () => void
}) {
  const [tab, setTab] = useState<AlertDetailsTab>('Annotations')

  return (
    <DetailsColumnSC>
      <DetailsPanelHeader title="Alert details">
        <DetailsPanelToggle
          label="Hide alert details"
          onClick={onCollapse}
        />
      </DetailsPanelHeader>
      <DetailsTabs
        tabs={ALERT_DETAILS_TABS}
        selected={tab}
        onChange={setTab}
      />
      <DetailsTabBodySC>
        {tab === 'Annotations' && (
          <KeyValueChips
            entries={getAlertAnnotations(alert)}
            emptyMessage="No annotations"
            emptyDescription="This alert was sent without any annotations."
          />
        )}
        {tab === 'Tags' && (
          <KeyValueChips
            entries={getAlertTagEntries(alert)}
            emptyMessage="No tags"
            emptyDescription="This alert was sent without any tags."
          />
        )}
        {tab === 'All information' && (
          <KeyValueCard
            entries={[
              ['Title', alert.title],
              ['Name', getAlertName(alert)],
              ['Source', humanizeObservabilityWebhookType(alert.type)],
              ['Severity', ALERT_SEVERITY_LABELS[alert.severity]],
              ['State', alertStateLabel(alert.state)],
              ['Cluster', alert.cluster?.name],
              ['Fingerprint', alert.fingerprint],
              ['URL', alert.url],
              [
                'Updated',
                alert.updatedAt &&
                  formatDateTime(alert.updatedAt, 'M/D/YYYY h:mma'),
              ],
              ['Message', alert.message],
            ]}
          />
        )}
      </DetailsTabBodySC>
    </DetailsColumnSC>
  )
}

function KeyValueSection({
  title,
  entries,
  valueAlign = 'left',
}: {
  title: string
  entries: [string, Nullable<string>][]
  // right: label fills the row and the value sits at its end (annotations)
  valueAlign?: 'left' | 'right'
}) {
  if (isEmpty(entries)) return null

  return (
    <SectionSC>
      <SectionTitleSC>{title}</SectionTitleSC>
      <KeyValueCard
        entries={entries}
        valueAlign={valueAlign}
      />
    </SectionSC>
  )
}

// Label/value rows, skipping empty values.
function KeyValueCard({
  entries,
  valueAlign = 'left',
}: {
  entries: [string, Nullable<string>][]
  valueAlign?: 'left' | 'right'
}) {
  return (
    <KeyValueCardSC>
      {entries.map(([label, value], i) => (
        <KeyValueRow
          key={`${label}-${i}`}
          label={label}
          value={value}
          valueAlign={valueAlign}
        />
      ))}
    </KeyValueCardSC>
  )
}

function KeyValueChips({
  entries,
  emptyMessage,
  emptyDescription,
}: {
  entries: [string, string][]
  emptyMessage: string
  emptyDescription: string
}) {
  if (isEmpty(entries))
    return (
      <WorkbenchEmptyState
        inset={false}
        message={emptyMessage}
        description={emptyDescription}
      />
    )

  return (
    <ChipsSC>
      {entries.map(([label, value], i) => (
        <Chip
          key={`${label}-${i}`}
          size="small"
          fillLevel={1}
          tooltip={`${label}: ${value}`}
          truncateWidth={360}
        >
          {label}: {value}
        </Chip>
      ))}
    </ChipsSC>
  )
}

function KeyValueRow({
  label,
  value,
  valueAlign = 'left',
}: {
  label: string
  value: Nullable<string>
  valueAlign?: 'left' | 'right'
}) {
  if (!value) return null

  return (
    <KeyValueRowSC>
      <KeyValueLabelSC $fill={valueAlign === 'right'}>{label}</KeyValueLabelSC>
      <KeyValueValueSC $align={valueAlign}>{value}</KeyValueValueSC>
    </KeyValueRowSC>
  )
}

const SeverityChipsSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexWrap: 'wrap',
  gap: theme.spacing.xsmall,
}))

const SummaryCardSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexWrap: 'wrap',
  gap: `${theme.spacing.medium} ${theme.spacing.large}`,
  padding: theme.spacing.large,
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.default,
}))

const SmallLinkSC = styled.div(({ theme }) => ({
  display: 'flex',
  minWidth: 0,
  '& a, & > span': { ...theme.partials.text.caption },
}))

const SectionSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
})

const SectionTitleSC = styled.h3(({ theme }) => ({
  ...theme.partials.text.body1,
  margin: 0,
  padding: `${theme.spacing.medium} 0 ${theme.spacing.small}`,
  color: theme.colors['text-xlight'],
}))

const KeyValueCardSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  padding: `${theme.spacing.xsmall} ${theme.spacing.large}`,
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.default,
  backgroundColor: theme.colors['fill-zero'],
}))

const KeyValueRowSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: `${theme.spacing.small} 0`,
  borderBottom: theme.borders.default,
  '&:last-child': { borderBottom: 'none' },
}))

const KeyValueLabelSC = styled.span<{ $fill: boolean }>(({ theme, $fill }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  ...($fill ? { flex: 1, minWidth: 0 } : { flexShrink: 0, width: 150 }),
  color: theme.colors['text-input-disabled'],
}))

const KeyValueValueSC = styled.span<{ $align: 'left' | 'right' }>(
  ({ theme, $align }) => ({
    ...theme.partials.text.body2,
    minWidth: 0,
    wordBreak: 'break-word',
    color: theme.colors.text,
    ...($align === 'right'
      ? { flexShrink: 0, maxWidth: '60%', textAlign: 'right' }
      : { flex: 1 }),
  })
)

const JobResultSC = styled.div(({ theme }) => ({
  paddingTop: theme.spacing.large,
}))

const ChipsSC = styled.div({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.625rem',
})
