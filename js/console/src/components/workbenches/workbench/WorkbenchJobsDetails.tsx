import {
  ArrowTopRightIcon,
  Flex,
  prettifyRepoUrl,
} from '@pluralsh/design-system'
import { WorkbenchEmptyState } from 'components/workbenches/common/WorkbenchEmptyState'
import { prettifyPrompt } from 'components/utils/contentEditableChips'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { StackedText } from 'components/utils/table/StackedText'
import {
  BoardEmptyList,
  EmptyListState,
  LoadMoreSentinel,
} from 'components/workbenches/common/WorkbenchBoard'
import {
  DetailsCaptionSC,
  DetailsPanelToggle,
  DetailsColumnSC,
  DetailsLayoutSC,
  DetailsLinkRowSC,
  DetailsListAgeSC,
  DetailsListItem,
  DetailsListItemsSC,
  DetailsListSC,
  DetailsListSearchSC,
  DetailsPanelHeader,
  DetailsStatusGutter,
  DetailsTabBodySC,
  DetailsTabs,
  getJobGutterStatus,
  useDetailsViewState,
} from 'components/workbenches/common/WorkbenchDetailsView'
import {
  WorkbenchJobPrIcon,
  WorkbenchPrStatusChip,
} from 'components/workbenches/common/WorkbenchJobPrIcon'
import { DisplayPopover } from 'components/utils/display/DisplayPanel'
import { WorkbenchSearchInput } from 'components/workbenches/common/WorkbenchSearchInput'
import {
  PullRequestBasicFragment,
  WorkbenchJobTinyFragment,
} from 'generated/graphql'
import { isEmpty } from 'lodash'
import { ReactNode, useMemo } from 'react'
import styled from 'styled-components'
import { formatShortAge, fromNow } from 'utils/datetime'
import { ensureURLValidity } from 'utils/url'
import {
  useSelectedJobTab,
  useWorkbenchJobTabsData,
  WorkbenchJobCommonTabContent,
  WorkbenchJobTabsData,
} from './job/WorkbenchJobPanel'
import { WorkbenchJobPrs } from './job/WorkbenchJobResult'
import { WorkbenchJobTriggerAlert } from './job/WorkbenchJobTriggerAlert'
import { WorkbenchJobTriggerIssue } from './job/WorkbenchJobTriggerIssue'
import { WorkbenchJobUsage } from './job/WorkbenchJobUsage'
import { WorkbenchJobConclusionPanel } from './WorkbenchJobConclusionPanel'

type DetailsTab =
  | 'Pull requests'
  | 'Ticket'
  | 'Alert'
  | 'Cost'
  | 'Eval'
  | 'Dashboard'
  | 'Topology'
  | 'Actions'

// Jobs details view: the job list (page sidebar) and the job panels.
export function useWorkbenchJobsDetails({
  workbenchId,
  jobs,
  loading,
  fetchingMore,
  hasNextPage,
  fetchNextPage,
  searchString,
  onSearchChange,
  active,
  emptyState,
  displayOptions,
  filtered,
}: {
  workbenchId: string
  jobs: WorkbenchJobTinyFragment[]
  // first load only (spinner); later fetches don't blank the view
  loading: boolean
  // a page or poll in flight, to pace loading more
  fetchingMore: boolean
  hasNextPage: boolean
  fetchNextPage: () => void
  searchString: string
  onSearchChange: (value: string) => void
  // the details view is shown
  active: boolean
  emptyState: EmptyListState
  // the page's display options, in a popover beside the search, so the view
  // can be switched back
  displayOptions: ReactNode
  filtered: boolean
}) {
  const { selected, setSelectedId, detailsOpen, setDetailsOpen } =
    useDetailsViewState(jobs)

  // the view isn't shown: skip building the list and panels for every item
  if (!active) return { sidebar: null, content: null }

  const sidebar = (
    <DetailsListSC>
      <DetailsListSearchSC>
        <WorkbenchSearchInput
          size="small"
          value={searchString}
          onChange={onSearchChange}
          placeholder="Search jobs"
        />
        {/* the row stretches its children, so this one opts out inline */}
        <div style={{ flex: 'none' }}>
          <DisplayPopover showDot={filtered}>{displayOptions}</DisplayPopover>
        </div>
      </DetailsListSearchSC>
      <DetailsListItemsSC>
        {isEmpty(jobs) ? (
          <BoardEmptyList
            noun="jobs"
            loading={loading}
            emptyState={emptyState}
            sidebar
          />
        ) : (
          jobs.map((job) => (
            <DetailsListItem
              key={job.id}
              selected={job.id === selected?.id}
              onSelect={() => setSelectedId(job.id)}
              gutter={
                <DetailsStatusGutter status={getJobGutterStatus(job.status)} />
              }
              // plain text: rendered markdown links and resource chips
              // would navigate away from inside the row's button
              title={prettifyPrompt(job.prompt ?? '')}
              subtitle={job.user?.name}
              end={
                <>
                  <WorkbenchJobPrIcon pullRequests={job.pullRequests} />
                  <DetailsListAgeSC>
                    {formatShortAge(job.insertedAt)}
                  </DetailsListAgeSC>
                </>
              }
            />
          ))
        )}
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
        noun="jobs"
        loading={false}
        emptyState={emptyState}
      />
    )
  ) : (
    <DetailsLayoutSC $panelCount={detailsOpen ? 2 : 1}>
      {selected && (
        <WorkbenchJobConclusionPanel
          key={`conclusion-${selected.id}`}
          jobId={selected.id}
          jobStatus={selected.status}
          workbenchId={selected.workbench?.id ?? workbenchId}
          headerActions={
            !detailsOpen && (
              <DetailsPanelToggle
                expand
                label="Show job details"
                onClick={() => setDetailsOpen(true)}
              />
            )
          }
        />
      )}
      {selected && detailsOpen && (
        <WorkbenchJobDetailsPanel
          key={`details-${selected.id}`}
          jobId={selected.id}
          onCollapse={() => setDetailsOpen(false)}
        />
      )}
    </DetailsLayoutSC>
  )

  return { sidebar, content }
}

function WorkbenchJobDetailsPanel({
  jobId,
  onCollapse,
}: {
  jobId: string
  onCollapse: () => void
}) {
  const data = useWorkbenchJobTabsData(jobId, { inDetailsView: true })
  const { job, isLoading } = data
  const tabs = useMemo(() => getDetailsTabs(data), [data])
  const [selectedTab, setSelectedTab] = useSelectedJobTab<DetailsTab>(
    tabs,
    'Pull requests'
  )

  return (
    <DetailsColumnSC>
      <DetailsPanelHeader title="Job details">
        {job?.updatedAt && (
          <DetailsCaptionSC>updated {fromNow(job.updatedAt)}</DetailsCaptionSC>
        )}
        <DetailsPanelToggle
          label="Hide job details"
          onClick={onCollapse}
        />
      </DetailsPanelHeader>
      {isLoading ? (
        <DetailsTabBodySC>
          <RectangleSkeleton
            $height={160}
            $width="100%"
          />
        </DetailsTabBodySC>
      ) : isEmpty(tabs) ? (
        <DetailsTabBodySC>
          <WorkbenchEmptyState
            inset={false}
            message="No job details yet"
            description="Activity, actions, and results will show up here as the job runs."
          />
        </DetailsTabBodySC>
      ) : (
        <>
          <DetailsTabs
            tabs={tabs.map(({ label }) => label)}
            selected={selectedTab}
            onChange={setSelectedTab}
          />
          <DetailsTabBodySC>
            <WorkbenchJobDetailsTabContent
              tab={selectedTab}
              data={data}
            />
          </DetailsTabBodySC>
        </>
      )}
    </DetailsColumnSC>
  )
}

function WorkbenchJobDetailsTabContent({
  tab,
  data: { job, generatedPrs, draftPrs },
}: {
  tab: DetailsTab
  data: WorkbenchJobTabsData
}) {
  if (!job?.id) return null

  switch (tab) {
    case 'Pull requests':
      return (
        <Flex
          direction="column"
          gap="xlarge"
        >
          {!isEmpty(generatedPrs) && (
            <PrListSC>
              {generatedPrs.map((pr) => (
                <PrRow
                  key={pr.id}
                  pr={pr}
                />
              ))}
            </PrListSC>
          )}
          {!isEmpty(draftPrs) && (
            <WorkbenchJobPrs
              generatedPrs={[]}
              draftPrs={draftPrs}
              workbenchId={job.workbench?.id ?? ''}
              workbenchName={job.workbench?.name ?? ''}
              jobId={job.id}
            />
          )}
        </Flex>
      )
    case 'Ticket':
      return <WorkbenchJobTriggerIssue issue={job.issue} />
    case 'Alert':
      return <WorkbenchJobTriggerAlert alert={job.alert} />
    case 'Cost':
      return job.usage ? <WorkbenchJobUsage usage={job.usage} /> : null
    default:
      return (
        <WorkbenchJobCommonTabContent
          tab={tab}
          job={job}
        />
      )
  }
}

function PrRow({ pr }: { pr: PullRequestBasicFragment }) {
  return (
    <DetailsLinkRowSC
      href={ensureURLValidity(pr.url) || undefined}
      target="_blank"
      rel="noopener noreferrer"
    >
      <StackedText
        truncate
        first={prettifyRepoUrl(pr.url, true)}
        firstPartialType="body2"
        firstColor="text"
        second={pr.title}
        css={{ flex: 1 }}
      />
      {pr.status && (
        <WorkbenchPrStatusChip
          status={pr.status}
          fillLevel={1}
        />
      )}
      <ArrowTopRightIcon
        size={12}
        color="icon-light"
        css={{ flexShrink: 0 }}
      />
    </DetailsLinkRowSC>
  )
}

function getDetailsTabs({
  job,
  generatedPrs,
  draftPrs,
  hasActions,
}: WorkbenchJobTabsData): { label: DetailsTab }[] {
  return (
    [
      (!isEmpty(generatedPrs) || !isEmpty(draftPrs)) && 'Pull requests',
      !!job?.issue && 'Ticket',
      !!job?.alert && 'Alert',
      !!job?.usage && 'Cost',
      !!job?.evalResult && 'Eval',
      !isEmpty(job?.result?.canvas) && 'Dashboard',
      !!job?.result?.topology && 'Topology',
      hasActions && 'Actions',
    ] as const
  )
    .filter((label): label is DetailsTab => !!label)
    .map((label) => ({ label }))
}

const PrListSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.375rem',
})
