import dayjs from 'dayjs'
import { startCase } from 'lodash'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { navInteractionFill } from 'components/utils/sidebar/SidebarItem'
import styled, { DefaultTheme } from 'styled-components'

import { truncateKeepingChips } from 'components/utils/contentEditableChips'
import { toCounts } from 'components/utils/display/DisplayPanel'
import { ListGroupHeader } from 'components/workbenches/common/WorkbenchGroupedList'
import { WorkbenchJobPrChip } from 'components/workbenches/common/WorkbenchJobPrIcon'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { TRUNCATE } from 'components/utils/truncate'
import {
  useWorkbenchJobStatusCountsQuery,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { WorkbenchJobsForStatusDocument } from 'generated/graphql-documents'
import { getWorkbenchJobAbsPath } from 'routes/workbenchesRoutesConsts'
import { fromNow } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'
import {
  GroupRefresh,
  JOB_STATUS_COLORS,
  JobStatusIcon,
  useJobDeltaRefresh,
} from './WorkbenchJobsGroupedList'
import { WorkbenchStoredPromptMarkdown } from './WorkbenchStoredPromptMarkdown'

const NAV_JOBS_PER_STATUS = 5
const NAV_JOBS_WINDOW_DAYS = 7
const RUNS_KEY_PATH = ['workbench', 'runs']
// a single line is shown, so there's no need to parse more than fits in it
const PROMPT_MAX_CHARS = 300

// open jobs first, then finished ones by outcome
const GROUP_ORDER = [
  WorkbenchJobStatus.Running,
  WorkbenchJobStatus.Pending,
  WorkbenchJobStatus.Paused,
  WorkbenchJobStatus.Successful,
  WorkbenchJobStatus.Failed,
  WorkbenchJobStatus.Cancelled,
]

// a small, status grouped list of recent jobs for the workbench nav
export function WorkbenchNavJobs({ workbenchId }: { workbenchId: string }) {
  // stable for the visit, so polling doesn't move the window every render
  const insertedAfter = useMemo(
    () => dayjs().subtract(NAV_JOBS_WINDOW_DAYS, 'day').toISOString(),
    []
  )
  const { data, previousData, refetch } = useWorkbenchJobStatusCountsQuery({
    variables: {
      id: workbenchId,
      q: undefined,
      prStates: undefined,
      userIds: undefined,
      insertedAfter,
    },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
    pollInterval: WORKBENCH_JOB_FALLBACK_POLL_INTERVAL,
  })
  // refreshes the counts and the groups a job left or joined
  const { listedStatuses, refresh } = useJobDeltaRefresh(workbenchId, refetch)

  const counts = toCounts(
    (data ?? previousData)?.workbench?.runCounts?.statuses,
    (e) => e.status
  )
  const statuses = GROUP_ORDER.filter((s) => (counts[s] ?? 0) > 0)

  if (statuses.length === 0) return null

  return (
    <ListSC>
      {statuses.map((status) => (
        <NavJobsGroup
          key={status}
          workbenchId={workbenchId}
          status={status}
          count={counts[status] ?? 0}
          insertedAfter={insertedAfter}
          listedStatuses={listedStatuses}
          refresh={refresh}
        />
      ))}
    </ListSC>
  )
}

function NavJobsGroup({
  workbenchId,
  status,
  count,
  insertedAfter,
  listedStatuses,
  refresh,
}: {
  workbenchId: string
  status: WorkbenchJobStatus
  count: number
  insertedAfter: string
  listedStatuses: Map<string, WorkbenchJobStatus>
  refresh: GroupRefresh
}) {
  const [open, setOpen] = useState(status !== WorkbenchJobStatus.Cancelled)

  return (
    <div>
      <GroupHeaderWrapSC>
        <ListGroupHeader
          group={{
            key: status,
            label: startCase(status.toLowerCase()),
            icon: <JobStatusIcon status={status} />,
            color: JOB_STATUS_COLORS[status],
            count,
          }}
          collapsed={!open}
          onToggle={() => setOpen((o) => !o)}
        />
      </GroupHeaderWrapSC>
      {open && (
        <NavJobsRows
          workbenchId={workbenchId}
          status={status}
          insertedAfter={insertedAfter}
          listedStatuses={listedStatuses}
          refresh={refresh}
        />
      )}
    </div>
  )
}

function NavJobsRows({
  workbenchId,
  status,
  insertedAfter,
  listedStatuses,
  refresh,
}: {
  workbenchId: string
  status: WorkbenchJobStatus
  insertedAfter: string
  listedStatuses: Map<string, WorkbenchJobStatus>
  refresh: GroupRefresh
}) {
  const { data, refetch } = useFetchPaginatedData(
    {
      pollInterval: WORKBENCH_JOB_FALLBACK_POLL_INTERVAL,
      query: WorkbenchJobsForStatusDocument,
      keyPath: RUNS_KEY_PATH,
      pageSize: NAV_JOBS_PER_STATUS,
      keepLoadedPages: true,
    },
    { id: workbenchId, status, insertedAfter }
  )
  const jobs = useMemo(() => mapExistingNodes(data?.workbench?.runs), [data])

  // keyed by this group's status rather than each job's: the subscription
  // rewrites a moved job's status in the cache before its delta is handled
  useEffect(() => {
    jobs.forEach((job) => listedStatuses.set(job.id, status))

    return () =>
      jobs.forEach((job) => {
        if (listedStatuses.get(job.id) === status) listedStatuses.delete(job.id)
      })
  }, [jobs, listedStatuses, status])

  const seenVersion = useRef(refresh.version)
  useEffect(() => {
    if (refresh.version === seenVersion.current) return
    seenVersion.current = refresh.version
    if (refresh.statuses.has(status)) refetch()
  }, [refetch, refresh, status])

  return (
    <>
      {jobs.map((job) => (
        <JobRowSC key={job.id}>
          <JobRowLinkSC
            to={getWorkbenchJobAbsPath({
              workbenchId: job.workbench?.id ?? workbenchId,
              jobId: job.id,
            })}
            aria-label="View job"
          />
          <JobBodySC>
            <JobTitleSC>
              <WorkbenchStoredPromptMarkdown
                text={truncateKeepingChips(job.prompt ?? '', PROMPT_MAX_CHARS)}
                density="tableCell"
                clampLines={1}
              />
            </JobTitleSC>
            <JobMetaSC>
              {[job.insertedAt && fromNow(job.insertedAt), job.user?.name]
                .filter(Boolean)
                .join(' · ')}
            </JobMetaSC>
          </JobBodySC>
          {/* above the row's link, so opening a PR doesn't also open the job */}
          <RaisedSC>
            <WorkbenchJobPrChip
              pullRequests={job.pullRequests}
              fillLevel={0}
              iconOnly
            />
          </RaisedSC>
        </JobRowSC>
      ))}
    </>
  )
}

// the app sidebar's fills, kept soft on light chrome
export function navItemFill(theme: DefaultTheme, state: 'active' | 'hover') {
  if (theme.mode === 'light')
    return navInteractionFill(
      theme.colors['fill-accent'],
      state === 'active' ? 0.04 : 0.025
    )
  return theme.colors[
    state === 'active' ? 'fill-zero-selected' : 'fill-zero-hover'
  ]
}

const ListSC = styled.div({ display: 'flex', flexDirection: 'column' })

// the devbox thread list's group headers
const GroupHeaderWrapSC = styled.div(({ theme }) => ({
  backgroundColor: theme.colors['fill-accent'],
  display: 'flex',
  flexDirection: 'column',
  padding: `${theme.spacing.xsmall} ${theme.spacing.xsmall} 0`,
  position: 'sticky',
  top: 0,
  zIndex: 1,
}))

// the devbox thread list's rows, inset like the nav's items; the row's link sits under its content, which
// can render links of its own, so links never nest
const JobRowSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  borderRadius: theme.borderRadiuses.medium,
  display: 'flex',
  gap: theme.spacing.xsmall,
  margin: `0 ${theme.spacing.xsmall}`,
  padding: `0 ${theme.spacing.xsmall}`,
  position: 'relative',
  '&:hover': { background: navItemFill(theme, 'hover') },
}))

const JobRowLinkSC = styled(Link)(({ theme }) => ({
  borderRadius: 'inherit',
  inset: 0,
  position: 'absolute',
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const JobBodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
  minWidth: 0,
  padding: `${theme.spacing.xsmall} 0`,
  pointerEvents: 'none',
  position: 'relative',
}))

const JobTitleSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  ...TRUNCATE,
  color: theme.colors.text,
}))

const JobMetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  color: theme.colors['text-xlight'],
}))

const RaisedSC = styled.div({
  display: 'flex',
  flexShrink: 0,
  position: 'relative',
})
