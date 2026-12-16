import {
  Button,
  Card,
  Flex,
  ICON_FRAME_ICON_SIZE,
  PlusIcon,
  SpinnerAlt,
  WarningIcon,
  BotIcon,
} from '@pluralsh/design-system'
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
  clickableCardStyles,
} from 'components/workbenches/common/WorkbenchBoard'
import { DETAILS_LIST_WIDTH } from 'components/workbenches/common/WorkbenchDetailsView'
import {
  GroupedListBody,
  GroupRowDateSC,
  GroupRowLinkSC,
  GroupRowRaisedSC,
  GroupRowSC,
  GroupRowTitleSC,
  ListGroup,
  WorkbenchGroupedList,
} from 'components/workbenches/common/WorkbenchGroupedList'
import { WorkbenchJobPrIcon } from 'components/workbenches/common/WorkbenchJobPrIcon'
import { WorkbenchMonitoringContent } from 'components/workbenches/common/WorkbenchMonitoringContent'
import {
  DevboxInstanceFragment,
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
import { formatShortAge, fromNow } from 'utils/datetime'
import { JOB_STATUS_COLORS, JobStatusIcon } from '../WorkbenchJobsGroupedList'
import { DevboxAgentIcon } from './DevboxChips'
import { isInstanceTerminal } from './devboxIdle'
import { pullRequestsStatus } from './devboxPullRequests'
import { SessionMenu, useSessionActions } from './DevboxSessionActions'
import {
  arrangeSessions,
  DevboxSessionsDisplay,
  hasSessionFilters,
  resetSessionFilters,
  sessionFilterEmptyKind,
} from './devboxSessionsDisplay'
import { agentLabel } from './devboxStartForm'
import { rowStatus, StatusSC, useSessions } from './DevboxThreadList'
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
      prIcon: prs.length > 0 && (
        <WorkbenchJobPrIcon
          pullRequests={prs}
          status={pullRequestsStatus(prs)}
        />
      ),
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
  prIcon: ReactNode
  menu: ReactNode
}

function SessionRow({
  thread,
  to,
  onClick,
  status,
  prIcon,
  menu,
}: SessionProps) {
  return (
    <GroupRowSC>
      <GroupRowLinkSC
        to={to}
        onClick={onClick}
        aria-label={`Open session: ${threadTitle(thread)}`}
      />
      <GroupRowTitleSC>{threadTitle(thread)}</GroupRowTitleSC>
      <RowMetaSC>
        {/* the group already says what's running */}
        {status && status.tone !== 'running' && (
          <StatusSC $attention={status.tone === 'attention'}>
            {status.label}
          </StatusSC>
        )}
        <Subagents count={thread.children.length} />
        <Agent thread={thread} />
      </RowMetaSC>
      {prIcon && <GroupRowRaisedSC>{prIcon}</GroupRowRaisedSC>}
      <GroupRowDateSC>{formatShortAge(thread.lastActivityAt)}</GroupRowDateSC>
      <RowMenuSC>{menu}</RowMenuSC>
    </GroupRowSC>
  )
}

function SessionCard({
  thread,
  to,
  onClick,
  status,
  prIcon,
  menu,
}: SessionProps) {
  return (
    <SessionCardSC>
      <CardTargetLinkSC
        to={to}
        onClick={onClick}
        aria-label={`Open session: ${threadTitle(thread)}`}
      />
      <Flex
        align="center"
        justify="space-between"
        gap="small"
      >
        <CaptionP $color="text-xlight">
          {fromNow(thread.lastActivityAt)}
        </CaptionP>
        <Flex
          as={CardRaisedSC}
          align="center"
          gap="xsmall"
        >
          {prIcon}
          {menu}
        </Flex>
      </Flex>
      <CardTitleSC>{threadTitle(thread)}</CardTitleSC>
      <CardMetaSC>
        <Agent thread={thread} />
        <Subagents count={thread.children.length} />
        {status && (
          <StatusSC
            $attention={status.tone === 'attention'}
            css={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 6,
              marginLeft: 'auto',
            }}
          >
            {status.tone === 'running' && <SpinnerAlt size={12} />}
            {status.label}
          </StatusSC>
        )}
      </CardMetaSC>
    </SessionCardSC>
  )
}

function Agent({ thread }: { thread: DevboxThreadNode }) {
  return (
    <MetaSC>
      <DevboxAgentIcon agent={thread.agent} />
      <span css={TRUNCATE}>{agentLabel(thread.agent)}</span>
    </MetaSC>
  )
}

function Subagents({ count }: { count: number }) {
  return (
    count > 0 && (
      <MetaSC>
        <BotIcon size={12} />
        {count} {count === 1 ? 'subagent' : 'subagents'}
      </MetaSC>
    )
  )
}

const MetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  minWidth: 0,
  whiteSpace: 'nowrap',
  color: theme.colors['text-xlight'],
}))

const RowMetaSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.medium,
  flexShrink: 0,
  pointerEvents: 'none',
}))

// as wide with or without a menu, so every row's columns line up
const RowMenuSC = styled(GroupRowRaisedSC)({
  width: 24,
  justifyContent: 'center',
})

const SessionCardSC = styled(Card)(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  minHeight: 120,
  padding: theme.spacing.medium,
  ...clickableCardStyles(theme),
}))

const CardTitleSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2,
  display: '-webkit-box',
  WebkitBoxOrient: 'vertical',
  WebkitLineClamp: 2,
  overflow: 'hidden',
  color: theme.colors.text,
}))

const CardMetaSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.medium,
  marginTop: 'auto',
  minWidth: 0,
}))
