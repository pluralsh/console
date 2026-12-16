import {
  Button,
  Chip,
  Flex,
  ICON_FRAME_ICON_SIZE,
  PlusIcon,
  WarningIcon,
  BotIcon,
} from '@pluralsh/design-system'
import { RunStatusIcon } from 'components/ai/agent-runs/AgentRunInfoDisplays'
import { StretchedFlex } from 'components/utils/StretchedFlex'
import { TRUNCATE } from 'components/utils/truncate'
import { CaptionP } from 'components/utils/typography/Text'
import {
  BoardCardGridSC,
  BoardEmptyList,
  BoardSC,
  BoardSectionSC,
  BoardTitle,
  CardRaisedSC,
  CardTargetLinkSC,
} from 'components/workbenches/common/WorkbenchBoard'
import { DETAILS_LIST_WIDTH } from 'components/workbenches/common/WorkbenchDetailsView'
import {
  GroupedListBody,
  GroupRowChipsSC,
  GroupRowDateSC,
  GroupRowLinkSC,
  GroupRowRaisedSC,
  GroupRowSC,
  GroupRowPerson,
  GroupRowTextSC,
  ListGroup,
  WorkbenchGroupedList,
} from 'components/workbenches/common/WorkbenchGroupedList'
import { WorkbenchJobPrChip } from 'components/workbenches/common/WorkbenchJobPrIcon'
import {
  WorkbenchUsageChips,
  WorkbenchUsageSummaryChip,
} from 'components/workbenches/common/WorkbenchUsageChips'
import { WorkbenchQueuedPromptChip } from 'components/workbenches/common/WorkbenchQueuedPromptChip'
import { WorkbenchMonitoringContent } from 'components/workbenches/common/WorkbenchMonitoringContent'
import {
  AgentRunStatus,
  DevboxInstanceFragment,
  DevboxPullRequestFragment,
  DevboxThreadStage,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { MouseEvent, ReactNode } from 'react'
import { Link, useLocation, useNavigate } from 'react-router-dom'
import {
  WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM,
  WORKBENCH_DEVBOX_FILE_QUERY_PARAM,
  WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_POSITION_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
  WORKBENCH_DEVBOX_VIEW_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import {
  JobCardActionsRowSC,
  JobCardBottomSectionSC,
  JobCardDividerSC,
  JobCardSC,
  JobCardUsageRowSC,
} from '../WorkbenchJobCard'
import { JOB_STATUS_COLORS, JobStatusIcon } from '../WorkbenchJobsGroupedList'
import { DevboxAgentIcon } from './DevboxChips'
import { isInstanceTerminal } from './devboxIdle'
import { SessionMenu, useSessionActions } from './DevboxSessionActions'
import {
  arrangeSessions,
  DevboxSessionsDisplay,
  hasSessionFilters,
  resetSessionFilters,
  sessionFilterEmptyKind,
} from './devboxSessionsDisplay'
import { agentLabel } from './devboxStartForm'
import { rowStatus, useSessions } from './DevboxThreadList'
import {
  DevboxThreadNode,
  groupThreadsByStage,
  NEW_SESSION,
  threadTitle,
} from './devboxThreads'
import { DevboxTimelineStore } from './devboxTimeline'

const ENDED = 'ENDED'

const GROUPS: Record<
  DevboxThreadStage,
  Pick<ListGroup<string>, 'icon' | 'color'>
> = {
  [DevboxThreadStage.NeedsReview]: {
    icon: (
      <WarningIcon
        size={14}
        color="icon-warning"
      />
    ),
    color: 'icon-warning',
  },
  [DevboxThreadStage.Running]: {
    icon: <JobStatusIcon status={WorkbenchJobStatus.Running} />,
    color: JOB_STATUS_COLORS[WorkbenchJobStatus.Running],
  },
  [DevboxThreadStage.Completed]: {
    icon: <JobStatusIcon status={WorkbenchJobStatus.Successful} />,
    color: JOB_STATUS_COLORS[WorkbenchJobStatus.Successful],
  },
}

const RUN_STATUS: Record<
  DevboxThreadStage,
  AgentRunStatus | WorkbenchJobStatus
> = {
  [DevboxThreadStage.NeedsReview]: AgentRunStatus.PendingApproval,
  [DevboxThreadStage.Running]: WorkbenchJobStatus.Running,
  [DevboxThreadStage.Completed]: WorkbenchJobStatus.Successful,
}

// opens a session in Details; back returns to the list or board
function useSessionLink() {
  const { pathname, search } = useLocation()
  return (threadId: string) => {
    const params = new URLSearchParams(search)
    for (const key of [
      WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM,
      WORKBENCH_DEVBOX_POSITION_QUERY_PARAM,
      // the session, rather than what else the main view last showed
      WORKBENCH_DEVBOX_VIEW_QUERY_PARAM,
      WORKBENCH_DEVBOX_FILE_QUERY_PARAM,
      WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM,
      WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM,
    ])
      params.delete(key)
    params.set(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM, threadId)
    return `${pathname}?${params}`
  }
}

// the List and Board views of an instance's sessions, like those of jobs
export function DevboxSessionsOverview({
  instance,
  timeline,
  display: { state, onChange },
  switcher,
  onOpen,
}: {
  instance: DevboxInstanceFragment
  timeline?: DevboxTimelineStore
  display: DevboxSessionsDisplay
  // picks another instance, as the sidebar isn't there to
  switcher: ReactNode
  // a session was opened here, not in a new tab
  onOpen?: () => void
}) {
  const navigate = useNavigate()
  const linkTo = useSessionLink()
  const { tree, stateOf, threadPrs } = useSessions(instance, timeline)
  const { actionsFor, dialogs } = useSessionActions(instance, (id) => {
    onOpen?.()
    navigate(linkTo(id))
  })
  const onLinkClick = (e: MouseEvent) => {
    if (!e.metaKey && !e.ctrlKey && !e.shiftKey) onOpen?.()
  }
  const ended = isInstanceTerminal(instance.status)
  const sessions = arrangeSessions(tree, state, ended)
  const onResetFilters = () => onChange(resetSessionFilters(state))
  const emptyState = {
    searching: false,
    filtered: tree.length > 0 && hasSessionFilters(state, ended),
    onResetFilters,
  }
  const sessionProps = (thread: DevboxThreadNode): SessionProps => {
    const prs = threadPrs.get(thread.id) ?? []
    return {
      thread,
      to: linkTo(thread.id),
      onClick: onLinkClick,
      status: rowStatus(thread, stateOf(thread), instance.status),
      prs,
      runStatus: ended
        ? WorkbenchJobStatus.Cancelled
        : thread.stage && RUN_STATUS[thread.stage],
      menu: (
        <SessionMenu
          prs={prs}
          instanceStatus={instance.status}
          {...actionsFor(thread)}
        />
      ),
    }
  }
  // nothing is running or waiting once the instance has ended
  const groups = ended
    ? [
        {
          key: ENDED,
          label: 'Ended',
          icon: <JobStatusIcon status={WorkbenchJobStatus.Cancelled} />,
          color: JOB_STATUS_COLORS[WorkbenchJobStatus.Cancelled],
          count: sessions.length,
          threads: sessions,
        },
      ].filter((g) => g.count)
    : groupThreadsByStage(sessions).map(({ stage, label, threads }) => ({
        key: stage as string,
        label,
        count: threads.length,
        threads,
        ...GROUPS[stage],
      }))

  return (
    <WorkbenchMonitoringContent
      error={null}
      filterEmptyKind={sessionFilterEmptyKind(state, tree, ended)}
      onResetFilters={onResetFilters}
      toolbar={
        <Flex
          align="center"
          justify="space-between"
          gap="medium"
        >
          <div css={{ width: DETAILS_LIST_WIDTH, minWidth: 0 }}>{switcher}</div>
          {!ended && (
            <Button
              small
              secondary
              as={Link}
              to={linkTo(NEW_SESSION)}
              onClick={onLinkClick}
              startIcon={<PlusIcon size={ICON_FRAME_ICON_SIZE.small} />}
            >
              New session
            </Button>
          )}
        </Flex>
      }
    >
      {state.view === 'board' ? (
        sessions.length ? (
          <BoardSC>
            <BoardSectionSC>
              <BoardTitle count={sessions.length}>All sessions</BoardTitle>
              <BoardCardGridSC>
                {sessions.map((thread) => (
                  <SessionCard
                    key={thread.id}
                    {...sessionProps(thread)}
                  />
                ))}
              </BoardCardGridSC>
            </BoardSectionSC>
          </BoardSC>
        ) : (
          <BoardEmptyList
            noun="sessions"
            loading={false}
            emptyState={emptyState}
          />
        )
      ) : (
        <WorkbenchGroupedList
          groups={groups}
          loading={false}
          noun="sessions"
          emptyState={emptyState}
          renderGroup={({ key, count }, scrollEl) => (
            <GroupedListBody
              items={groups.find((g) => g.key === key)?.threads ?? []}
              loading={false}
              count={count}
              pageInfo={undefined}
              fetchingMore={false}
              fetchNextPage={() => {}}
              scrollEl={scrollEl}
              getKey={(thread) => thread.id}
              renderRow={(thread) => <SessionRow {...sessionProps(thread)} />}
            />
          )}
        />
      )}
      {dialogs}
    </WorkbenchMonitoringContent>
  )
}

type SessionProps = {
  thread: DevboxThreadNode
  to: string
  onClick: (e: MouseEvent) => void
  status: ReturnType<typeof rowStatus>
  // the same status, as a job's, for the card's icon
  runStatus: Nullable<AgentRunStatus | WorkbenchJobStatus>
  prs: DevboxPullRequestFragment[]
  menu: ReactNode
}

function SessionRow({ thread, to, onClick, status, prs, menu }: SessionProps) {
  return (
    <GroupRowSC>
      <GroupRowLinkSC
        to={to}
        onClick={onClick}
        aria-label={`Open session: ${threadTitle(thread)}`}
      />
      <GroupRowTextSC>{threadTitle(thread)}</GroupRowTextSC>
      <GroupRowChipsSC>
        <SessionChips
          thread={thread}
          status={status}
          prs={prs}
        />
        {thread.usage && <WorkbenchUsageSummaryChip usage={thread.usage} />}
        <QueuedPrompts thread={thread} />
      </GroupRowChipsSC>
      <GroupRowPerson user={thread.user} />
      <GroupRowDateSC>
        {formatDateTime(thread.lastActivityAt, 'MMM D')}
      </GroupRowDateSC>
      <RowMenuSC>{menu}</RowMenuSC>
    </GroupRowSC>
  )
}

function SessionCard({
  thread,
  to,
  onClick,
  runStatus,
  status,
  prs,
  menu,
}: SessionProps) {
  return (
    <JobCardSC>
      <CardTargetLinkSC
        to={to}
        onClick={onClick}
        aria-label={`Open session: ${threadTitle(thread)}`}
      />
      <StretchedFlex>
        <CaptionP
          $color="text-xlight"
          css={TRUNCATE}
        >
          {thread.user?.name}
        </CaptionP>
        <StretchedFlex
          gap="small"
          css={{ width: 'auto' }}
        >
          <CaptionP $color="text-xlight">
            {fromNow(thread.lastActivityAt)}
          </CaptionP>
          <RunStatusIcon
            fullColor
            status={runStatus}
          />
        </StretchedFlex>
      </StretchedFlex>
      <CardTitleSC>{threadTitle(thread)}</CardTitleSC>
      <JobCardUsageRowSC as={CardRaisedSC}>
        <WorkbenchUsageChips usage={thread.usage} />
      </JobCardUsageRowSC>
      <JobCardBottomSectionSC>
        <JobCardDividerSC />
        <JobCardActionsRowSC
          as={CardRaisedSC}
          css={{ gap: 8 }}
        >
          <SessionChips
            thread={thread}
            status={status}
            prs={prs}
            fillLevel={2}
          />
          <QueuedPrompts
            thread={thread}
            fillLevel={2}
          />
          <div css={{ marginLeft: 'auto', flexShrink: 0 }}>{menu}</div>
        </JobCardActionsRowSC>
      </JobCardBottomSectionSC>
    </JobCardSC>
  )
}

// what the session's group, or its card's icon, doesn't already say
function SessionChips({
  thread,
  status,
  prs,
  fillLevel = 1,
}: Pick<SessionProps, 'thread' | 'status' | 'prs'> & {
  fillLevel?: 1 | 2
}) {
  const subagents = thread.children.length
  const attention = status?.tone === 'attention'
  const shown =
    status && status.tone !== 'running' && status.label !== 'Needs review'

  return (
    <>
      {shown && (
        <Chip
          size="small"
          fillLevel={fillLevel}
          icon={attention ? <WarningIcon /> : undefined}
          iconColor="icon-warning"
          css={CHIP_CSS}
        >
          {status.label}
        </Chip>
      )}
      {subagents > 0 && (
        <Chip
          size="small"
          fillLevel={fillLevel}
          icon={<BotIcon />}
          tooltip={`${subagents} ${subagents === 1 ? 'subagent' : 'subagents'}`}
          css={CHIP_CSS}
        >
          {subagents}
        </Chip>
      )}
      <Chip
        size="small"
        fillLevel={fillLevel}
        icon={<DevboxAgentIcon agent={thread.agent} />}
        css={CHIP_CSS}
      >
        {agentLabel(thread.agent)}
      </Chip>
      <WorkbenchJobPrChip
        pullRequests={prs}
        fillLevel={fillLevel}
      />
    </>
  )
}

function QueuedPrompts({
  thread,
  fillLevel,
}: {
  thread: DevboxThreadNode
  fillLevel?: 1 | 2
}) {
  return (
    <WorkbenchQueuedPromptChip
      count={thread.queuedPrompts?.length}
      fillLevel={fillLevel}
    />
  )
}

const CHIP_CSS = {
  flexShrink: 0,
  '& .children': { whiteSpace: 'nowrap' },
} as const

// as wide with or without a menu, so every row's columns line up
const RowMenuSC = styled(GroupRowRaisedSC)({
  width: 24,
  justifyContent: 'center',
})

// as a job card's prompt
const CardTitleSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2LooseLineHeight,
  display: '-webkit-box',
  WebkitBoxOrient: 'vertical',
  WebkitLineClamp: 2,
  overflow: 'hidden',
  color: theme.colors['text-long-form'],
}))
