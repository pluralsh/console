import { AppIcon, Tooltip } from '@pluralsh/design-system'
import dayjs from 'dayjs'
import { startCase } from 'lodash'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { navItemFill } from 'components/utils/sidebar/SidebarItem'
import styled from 'styled-components'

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
import { formatShortAge, fromNow } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'
import {
  GroupRefresh,
  JOB_STATUS_COLORS,
  JobStatusIcon,
  useJobDeltaRefresh,
} from './WorkbenchJobsGroupedList'
import { JobSourceChips } from './WorkbenchJobsTable'
import { WorkbenchStoredPromptMarkdown } from './WorkbenchStoredPromptMarkdown'

const JOBS_PER_STATUS = 5
const JOBS_WINDOW_DAYS = 7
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

// a compact, status grouped list of recent jobs, for narrow columns
export function WorkbenchCompactJobs({ workbenchId }: { workbenchId: string }) {
  // stable for the visit, so polling doesn't move the window every render
  const insertedAfter = useMemo(
    () => dayjs().subtract(JOBS_WINDOW_DAYS, 'day').toISOString(),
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
        <JobsGroup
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

function JobsGroup({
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
      {open && (
        <JobsRows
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

function JobsRows({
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
      pageSize: JOBS_PER_STATUS,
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
        <CompactRowSC key={job.id}>
          <CompactRowLinkSC
            to={getWorkbenchJobAbsPath({
              workbenchId: job.workbench?.id ?? workbenchId,
              jobId: job.id,
            })}
            aria-label="View job"
          />
          <CompactRowTitleSC>
            <WorkbenchStoredPromptMarkdown
              text={truncateKeepingChips(job.prompt ?? '', PROMPT_MAX_CHARS)}
              density="tableCell"
              clampLines={1}
            />
          </CompactRowTitleSC>
          {/* above the row's link, so opening a chip doesn't also open the job */}
          <CompactRowRaisedSC>
            <JobSourceChips
              job={job}
              fillLevel={1}
            />
            <WorkbenchJobPrChip
              pullRequests={job.pullRequests}
              fillLevel={0}
              iconOnly
            />
          </CompactRowRaisedSC>
          <CompactRowTail
            user={job.user}
            date={job.insertedAt}
          />
        </CompactRowSC>
      ))}
    </>
  )
}

// who started a row's job or devbox, and how long ago, in fixed columns so
// every row's ends line up
export function CompactRowTail({
  user,
  date,
}: {
  user: Nullable<{ name: string; profile?: Nullable<string> }>
  date: Nullable<string>
}) {
  return (
    <>
      <CompactRowAvatarSC>
        {user && (
          <Tooltip
            placement="top"
            label={user.name}
          >
            <AppIcon
              url={user.profile ?? undefined}
              name={user.name}
              size="xxxsmall"
              spacing={user.profile ? 'none' : undefined}
            />
          </Tooltip>
        )}
      </CompactRowAvatarSC>
      <CompactRowAgeSC title={date ? fromNow(date) : undefined}>
        {date ? formatShortAge(date) : ''}
      </CompactRowAgeSC>
    </>
  )
}

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
}))

// A compact row on one line, shared with launch's devboxes so the two columns
// match: inset like the sidebar's items. The row's link sits under its
// content, which can render links of its own, so links never nest
export const CompactRowSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  borderRadius: theme.borderRadiuses.medium,
  display: 'flex',
  gap: theme.spacing.small,
  height: 36,
  margin: `0 ${theme.spacing.xsmall}`,
  padding: `0 ${theme.spacing.small}`,
  position: 'relative',
  '&:hover': { background: navItemFill(theme, 'hover') },
}))

export const CompactRowLinkSC = styled(Link)(({ theme }) => ({
  borderRadius: 'inherit',
  inset: 0,
  position: 'absolute',
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

export const CompactRowTitleSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  ...TRUNCATE,
  color: theme.colors.text,
  flex: 1,
  minWidth: 0,
  pointerEvents: 'none',
  position: 'relative',
}))

// raised above the row's link so its chips stay clickable; only the chips
// take the pointer, so a click between them still opens the row
export const CompactRowRaisedSC = styled.div(({ theme }) => ({
  pointerEvents: 'none',
  '& > *': { pointerEvents: 'auto' },
  alignItems: 'center',
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.xsmall,
  maxWidth: '50%',
  minWidth: 0,
  position: 'relative',
}))

const CompactRowAvatarSC = styled.div({
  display: 'flex',
  flexShrink: 0,
  justifyContent: 'center',
  position: 'relative',
  width: 20,
})

const CompactRowAgeSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  flexShrink: 0,
  pointerEvents: 'none',
  position: 'relative',
  textAlign: 'right',
  width: 32,
}))
