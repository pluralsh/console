import { CaretDownIcon, CaretRightIcon } from '@pluralsh/design-system'
import dayjs from 'dayjs'
import { startCase } from 'lodash'
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import styled from 'styled-components'

import { toCounts } from 'components/utils/display/DisplayPanel'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { TRUNCATE } from 'components/utils/truncate'
import {
  Delta,
  useWorkbenchJobStatusCountsQuery,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { WorkbenchJobsForStatusDocument } from 'generated/graphql-documents'
import { getWorkbenchJobAbsPath } from 'routes/workbenchesRoutesConsts'
import { mapExistingNodes } from 'utils/graphql'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'
import { useWorkbenchJobDeltaListener } from './useWorkbenchJobsDelta'
import { JobStatusIcon } from './WorkbenchJobsGroupedList'
import { WorkbenchStoredPromptMarkdown } from './WorkbenchStoredPromptMarkdown'

const NAV_JOBS_PER_STATUS = 5
const NAV_JOBS_WINDOW_DAYS = 7
const RUNS_KEY_PATH = ['workbench', 'runs']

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
  const [version, setVersion] = useState(0)
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  useEffect(() => () => clearTimeout(timer.current), [])

  // gathers a burst of deltas into one refresh of the counts and groups
  useWorkbenchJobDeltaListener(workbenchId, (delta) => {
    if (delta === Delta.Update || timer.current) return
    timer.current = setTimeout(() => {
      timer.current = undefined
      refetch()
      setVersion((v) => v + 1)
    }, 300)
  })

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
          version={version}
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
  version,
}: {
  workbenchId: string
  status: WorkbenchJobStatus
  count: number
  insertedAfter: string
  version: number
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
          version={version}
        />
      )}
    </div>
  )
}

function NavJobsRows({
  workbenchId,
  status,
  insertedAfter,
  version,
}: {
  workbenchId: string
  status: WorkbenchJobStatus
  insertedAfter: string
  version: number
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

  const seen = useRef(version)
  useEffect(() => {
    if (seen.current === version) return
    seen.current = version
    refetch()
  }, [refetch, version])

  return (
    <>
      {jobs.map((job) => (
        <JobRowSC
          key={job.id}
          to={getWorkbenchJobAbsPath({
            workbenchId: job.workbench?.id ?? workbenchId,
            jobId: job.id,
          })}
        >
          <WorkbenchStoredPromptMarkdown
            text={(job.prompt ?? '').slice(0, 120)}
            density="tableCell"
            clampLines={1}
          />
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

const JobRowSC = styled(Link)(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors['text-light'],
  display: 'block',
  marginLeft: theme.spacing.large,
  padding: `${theme.spacing.xxsmall}px ${theme.spacing.xsmall}px`,
  textDecoration: 'none',
  '&:hover': {
    backgroundColor: theme.colors['fill-zero-hover'],
    color: theme.colors.text,
  },
}))
