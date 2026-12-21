import { CaretDownIcon, CaretRightIcon } from '@pluralsh/design-system'
import dayjs from 'dayjs'
import { startCase } from 'lodash'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import styled from 'styled-components'

import { truncateKeepingChips } from 'components/utils/contentEditableChips'
import { toCounts } from 'components/utils/display/DisplayPanel'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { TRUNCATE } from 'components/utils/truncate'
import {
  useWorkbenchJobStatusCountsQuery,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { WorkbenchJobsForStatusDocument } from 'generated/graphql-documents'
import { getWorkbenchJobAbsPath } from 'routes/workbenchesRoutesConsts'
import { mapExistingNodes } from 'utils/graphql'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'
import {
  GroupRefresh,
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
      <GroupHeaderSC
        type="button"
        onClick={() => setOpen((o) => !o)}
      >
        {open ? <CaretDownIcon size={10} /> : <CaretRightIcon size={10} />}
        <JobStatusIcon status={status} />
        <span css={{ flex: 1, textAlign: 'left' }}>
          {startCase(status.toLowerCase())}
        </span>
        <span>{count}</span>
      </GroupHeaderSC>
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
          <JobPromptSC>
            <WorkbenchStoredPromptMarkdown
              text={truncateKeepingChips(job.prompt ?? '', PROMPT_MAX_CHARS)}
              density="tableCell"
              clampLines={1}
            />
          </JobPromptSC>
        </JobRowSC>
      ))}
    </>
  )
}

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
}))

const GroupHeaderSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.caption,
  alignItems: 'center',
  color: theme.colors['text-light'],
  display: 'flex',
  gap: theme.spacing.xsmall,
  padding: `${theme.spacing.xxsmall}px ${theme.spacing.xsmall}px`,
  width: '100%',
  '&:hover': { color: theme.colors.text },
}))

// the row's link sits under its prompt, which can render links of its own, so
// links never nest; the prompt is a non-interactive preview
const JobRowSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors['text-light'],
  marginLeft: theme.spacing.large,
  padding: `${theme.spacing.xxsmall}px ${theme.spacing.xsmall}px`,
  position: 'relative',
  '&:has(> a:hover)': {
    backgroundColor: theme.colors['fill-zero-hover'],
    color: theme.colors.text,
  },
}))

const JobRowLinkSC = styled(Link)(({ theme }) => ({
  borderRadius: 'inherit',
  inset: 0,
  position: 'absolute',
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const JobPromptSC = styled.div({
  ...TRUNCATE,
  pointerEvents: 'none',
  position: 'relative',
})
