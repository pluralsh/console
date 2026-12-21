import { Button, Chip, Flex, Modal, Tooltip } from '@pluralsh/design-system'
import { WorkbenchEmptyText } from 'components/workbenches/common/WorkbenchEmptyState'
import {
  DetailsListAgeSC,
  DetailsIconTitleSC,
  DetailsListItem,
  DetailsStatusGutter,
} from 'components/workbenches/common/WorkbenchDetailsView'
import { WorkbenchJobPrIcon } from 'components/workbenches/common/WorkbenchJobPrIcon'
import { QuickFilterChip } from 'components/workbenches/common/QuickFilterChip'
import { GqlError } from 'components/utils/Alert'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { TRUNCATE } from 'components/utils/truncate'
import { CaptionP } from 'components/utils/typography/Text'
import {
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  DevboxPullRequestFragment,
  DevboxThreadFragment,
  DevboxThreadStage,
  useDevboxImportableSessionsQuery,
  useImportDevboxThreadMutation,
} from 'generated/graphql'
import { ComponentProps, useMemo, useState } from 'react'
import styled from 'styled-components'
import { formatShortAge, fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { DevboxAgentMark } from './DevboxChips'
import {
  ConditionIcon,
  DevboxInstanceCondition,
} from './DevboxInstanceStatusIcon'
import { isInstanceLive, isInstanceTerminal } from './devboxIdle'
import {
  pullRequestsByThread,
  pullRequestsStatus,
  useDevboxPullRequests,
} from './devboxPullRequests'
import { attributeInteractions } from './devboxApprovals'
import { agentLabel } from './devboxStartForm'
import { DevboxTimelineStore } from './devboxTimeline'
import { pendingInteractionsFor } from './devboxSubagentState'
import {
  buildThreadTree,
  DevboxThreadAction,
  DevboxThreadNode,
  DevboxThreadState,
  groupThreadsByStage,
  threadState,
  threadTitle,
} from './devboxThreads'
import { SessionMenu, useSessionActions } from './DevboxSessionActions'
import {
  ALL_SESSION_STAGES,
  allStagesSelected,
  arrangeSessions,
  DevboxSessionsDisplay,
  resetSessionFilters,
  sessionCounts,
  toggleStageChip,
} from './devboxSessionsDisplay'
import { BoardEmptyList } from 'components/workbenches/common/WorkbenchBoard'
import { useStableOrder } from './useStableOrder'

const STAGE_FILTERS: Record<
  DevboxThreadStage,
  { label: string; severity: ChipSeverity }
> = {
  [DevboxThreadStage.NeedsReview]: { label: 'Review', severity: 'warning' },
  [DevboxThreadStage.Running]: { label: 'Running', severity: 'info' },
  [DevboxThreadStage.Completed]: { label: 'Done', severity: 'success' },
}

type ChipSeverity = NonNullable<ComponentProps<typeof Chip>['severity']>

// what a row says about its session; nothing once it's done. An instance that
// stopped mid-turn leaves its sessions' states as they were, so they're read
// against the instance's own
export function rowStatus(
  { stage }: DevboxThreadFragment,
  state: DevboxThreadState,
  instanceStatus: DevboxInstanceStatus
): Nullable<{ label: string; tone: 'attention' | 'running' | 'muted' }> {
  if (isInstanceTerminal(instanceStatus)) return null
  if (state === 'awaiting approval')
    return { label: 'Awaiting approval', tone: 'attention' }
  if (state === 'needs you') return { label: 'Needs you', tone: 'attention' }
  if (state === 'waiting') return { label: 'Waiting', tone: 'muted' }
  if (state === 'running' || stage === DevboxThreadStage.Running)
    return isInstanceLive(instanceStatus)
      ? { label: 'Running', tone: 'running' }
      : { label: 'Paused', tone: 'muted' }
  if (stage === DevboxThreadStage.NeedsReview)
    return { label: 'Needs review', tone: 'attention' }
  return null
}

const STAGE_CONDITION: Record<DevboxThreadStage, DevboxInstanceCondition> = {
  [DevboxThreadStage.NeedsReview]: 'needsYou',
  [DevboxThreadStage.Running]: 'running',
  [DevboxThreadStage.Completed]: 'completed',
}

// how far along a session is, as its group in the list says
export function sessionCondition(
  { stage }: DevboxThreadFragment,
  instanceStatus: DevboxInstanceStatus
): Nullable<DevboxInstanceCondition> {
  if (isInstanceTerminal(instanceStatus)) return 'stopped'
  return stage ? STAGE_CONDITION[stage] : null
}

// an instance's sessions, latest activity first, with each one's live state and
// pull requests
export function useSessions(
  instance: DevboxInstanceFragment,
  timeline?: DevboxTimelineStore
) {
  // threads sort by last activity, which two busy ones keep trading
  const tree = useStableOrder(buildThreadTree(instance.threads))
  const interactions = attributeInteractions(
    (instance.interactions ?? []).filter(isNonNullable),
    (instance.threads ?? []).filter(isNonNullable),
    timeline
  )
  const { pullRequests } = useDevboxPullRequests(instance.id)
  const threadPrs = useMemo(
    () => pullRequestsByThread(pullRequests),
    [pullRequests]
  )
  return {
    tree,
    stateOf: (thread: DevboxThreadFragment) =>
      threadState(thread, pendingInteractionsFor(thread, interactions)),
    threadPrs,
  }
}

export function DevboxThreadList({
  instance,
  timeline,
  selectedThreadId,
  onSelect,
  display: { state: display, onChange },
}: {
  instance: DevboxInstanceFragment
  timeline?: DevboxTimelineStore
  selectedThreadId: Nullable<string>
  onSelect: (threadId: string) => void
  display: DevboxSessionsDisplay
}) {
  const { tree, stateOf, threadPrs } = useSessions(instance, timeline)
  const { actionsFor, dialogs } = useSessionActions(instance, onSelect)
  const unread = useUnreadThreads(
    (instance.threads ?? []).filter(isNonNullable),
    selectedThreadId
  )
  if (!tree.length)
    return <WorkbenchEmptyText>No sessions yet</WorkbenchEmptyText>

  const renderThread = (thread: DevboxThreadNode) => {
    return (
      <div key={thread.id}>
        <ThreadRow
          thread={thread}
          state={stateOf(thread)}
          instanceStatus={instance.status}
          selected={thread.id === selectedThreadId}
          unread={unread.has(thread.id)}
          prs={threadPrs.get(thread.id)}
          onSelect={() => onSelect(thread.id)}
          {...actionsFor(thread)}
        />
        {thread.children.map((child) => (
          <ThreadRow
            key={child.id}
            nested
            thread={child}
            state={stateOf(child)}
            instanceStatus={instance.status}
            selected={child.id === selectedThreadId}
            unread={unread.has(child.id)}
            prs={threadPrs.get(child.id)}
            onSelect={() => onSelect(child.id)}
          />
        ))}
      </div>
    )
  }

  // nothing is running or waiting once the instance has ended
  const ended = isInstanceTerminal(instance.status)
  const { stages } = display
  const setStages = (next: DevboxThreadStage[]) =>
    onChange({ ...display, stages: next })
  const all = allStagesSelected(stages)
  const counts = sessionCounts(tree).stages
  // a picked status keeps its chip once its last session moves on
  const chips = ended
    ? []
    : ALL_SESSION_STAGES.filter(
        (stage) => counts[stage] || (!all && stages.includes(stage))
      )
  const arranged = arrangeSessions(tree, display, ended)
  const shown = ended
    ? arranged
    : groupThreadsByStage(arranged).flatMap((g) => g.threads)

  return (
    <ListSC>
      {chips.length > 1 && (
        <FiltersSC>
          <QuickFilterChip
            label="All"
            severity="neutral"
            count={tree.length}
            active={all}
            onClick={() => setStages(ALL_SESSION_STAGES)}
          />
          {chips.map((stage) => (
            <QuickFilterChip
              key={stage}
              label={STAGE_FILTERS[stage].label}
              severity={STAGE_FILTERS[stage].severity}
              count={counts[stage] ?? 0}
              active={!all && stages.includes(stage)}
              onClick={() => setStages(toggleStageChip(stages, stage))}
            />
          ))}
        </FiltersSC>
      )}
      {shown.length ? (
        shown.map(renderThread)
      ) : (
        <BoardEmptyList
          sidebar
          noun="sessions"
          loading={false}
          emptyState={{
            searching: false,
            filtered: true,
            onResetFilters: () => onChange(resetSessionFilters(display)),
          }}
        />
      )}
      {dialogs}
    </ListSC>
  )
}

// a thread is unread when it has activity the viewer hasn't opened since
function useUnreadThreads(
  threads: { id: string; lastActivityAt?: Nullable<string> }[],
  selectedId: Nullable<string>
) {
  // the last activity the user saw per thread; first sight counts as read
  const [seen, setSeen] = useState<Record<string, string>>({})
  const newlySeen = Object.fromEntries(
    threads
      .filter((t) => !(t.id in seen) || t.id === selectedId)
      .map((t) => [t.id, t.lastActivityAt ?? ''])
      .filter(([id, activity]) => seen[id] !== activity)
  )
  if (Object.keys(newlySeen).length) setSeen({ ...seen, ...newlySeen })
  return new Set(
    threads
      .filter(
        (t) =>
          t.id !== selectedId &&
          t.id in seen &&
          (t.lastActivityAt ?? '') > seen[t.id]
      )
      .map((t) => t.id)
  )
}

// a session as a row of the list the jobs, issues and alerts views use
export function ThreadRow({
  thread,
  state,
  selected,
  unread,
  instanceStatus,
  nested = false,
  prs = [],
  onSelect,
  actions = [],
  blocked = [],
  onAction,
}: {
  thread: DevboxThreadFragment
  state: DevboxThreadState
  selected: boolean
  unread: boolean
  instanceStatus: DevboxInstanceStatus
  nested?: boolean
  prs?: DevboxPullRequestFragment[]
  onSelect: () => void
  actions?: DevboxThreadAction[]
  // actions shown but not available right now
  blocked?: DevboxThreadAction[]
  onAction?: (action: DevboxThreadAction) => void
}) {
  const status = rowStatus(thread, state, instanceStatus)
  const running = status?.tone === 'running'
  const condition =
    status?.label === 'Paused'
      ? 'suspended'
      : status?.tone === 'attention'
        ? 'needsYou'
        : running
          ? 'running'
          : sessionCondition(thread, instanceStatus)
  const progressLabel =
    status?.label ?? (condition === 'stopped' ? 'Ended' : 'Completed')
  return (
    <DetailsListItem
      nested={nested}
      selected={selected}
      onSelect={onSelect}
      gutter={
        running ? (
          // its progress icon says so too
          <GutterMarkSC aria-hidden>
            <DetailsStatusGutter status="running" />
          </GutterMarkSC>
        ) : unread ? (
          <UnreadDotSC
            role="img"
            aria-label="Unread"
          />
        ) : null
      }
      title={
        // a subagent runs on its parent's agent, marked on the row above
        nested ? (
          threadTitle(thread)
        ) : (
          <DetailsIconTitleSC>
            <DevboxAgentMark agent={thread.agent} />
            <span>{threadTitle(thread)}</span>
          </DetailsIconTitleSC>
        )
      }
      subtitle={
        status && !running ? (
          <StatusSC $attention={status.tone === 'attention'}>
            {status.label}
          </StatusSC>
        ) : null
      }
      end={
        <>
          <WorkbenchJobPrIcon
            pullRequests={prs}
            status={pullRequestsStatus(prs)}
          />
          <ProgressSC>
            {condition && (
              <Tooltip
                label={progressLabel}
                placement="top"
              >
                <GutterMarkSC
                  role="img"
                  aria-label={progressLabel}
                >
                  <ConditionIcon condition={condition} />
                </GutterMarkSC>
              </Tooltip>
            )}
          </ProgressSC>
          <DetailsListAgeSC>
            {formatShortAge(thread.lastActivityAt)}
          </DetailsListAgeSC>
        </>
      }
      actions={
        actions.length + prs.length > 0 && (
          <SessionMenu
            prs={prs}
            actions={actions}
            blocked={blocked}
            instanceStatus={instanceStatus}
            onAction={onAction}
          />
        )
      }
    />
  )
}

export function ImportThreadModal({
  instance,
  onClose,
  onImported,
}: {
  instance: DevboxInstanceFragment
  onClose: () => void
  onImported: (threadId: string) => void
}) {
  const { data, loading, error } = useDevboxImportableSessionsQuery({
    variables: { instanceId: instance.id },
    fetchPolicy: 'network-only',
  })
  const sessions = (data?.devboxImportableSessions ?? []).filter(isNonNullable)
  const [importSession, importState] = useImportDevboxThreadMutation({
    onCompleted: (d) => {
      if (d.importDevboxThread?.id) onImported(d.importDevboxThread.id)
      onClose()
    },
  })

  return (
    <Modal
      open
      onClose={onClose}
      header="Import a session"
      size="large"
    >
      <Flex
        direction="column"
        gap="small"
      >
        <CaptionP $color="text-light">
          Sessions the agents already have on this box, e.g. from a CLI run in
          the terminal.
        </CaptionP>
        {error && <GqlError error={error} />}
        {importState.error && <GqlError error={importState.error} />}
        {loading && (
          <>
            <RectangleSkeleton $height="xlarge" />
            <RectangleSkeleton $height="xlarge" />
          </>
        )}
        {!loading && !sessions.length && (
          <CaptionP $color="text-xlight">No importable sessions.</CaptionP>
        )}
        {sessions.map((s) => (
          <Flex
            key={`${s.agent}:${s.sessionId}`}
            justify="space-between"
            align="center"
            gap="small"
          >
            <Flex direction="column">
              <span>{s.title || s.sessionId}</span>
              <ThreadMetaSC>
                {agentLabel(s.agent)}
                {s.cwd ? ` · ${s.cwd}` : ''}
                {s.updatedAt ? ` · ${fromNow(s.updatedAt)}` : ''}
              </ThreadMetaSC>
            </Flex>
            <Button
              small
              secondary
              disabled={importState.loading || !s.agent}
              onClick={() =>
                s.agent &&
                importSession({
                  variables: {
                    instanceId: instance.id,
                    attributes: {
                      agent: s.agent,
                      sessionId: s.sessionId,
                      cwd: s.cwd,
                      title: s.title,
                    },
                  },
                })
              }
            >
              Import
            </Button>
          </Flex>
        ))}
      </Flex>
    </Modal>
  )
}

const ListSC = styled.div({ display: 'flex', flexDirection: 'column' })

// one line that scrolls when it has to, like the evals list's
const FiltersSC = styled.div(({ theme }) => ({
  position: 'sticky',
  top: 0,
  zIndex: 1,
  display: 'flex',
  gap: theme.spacing.xxsmall,
  padding: `${theme.spacing.xsmall} ${theme.spacing.medium} ${theme.spacing.small}`,
  borderBottom: theme.borders.hairline,
  overflowX: 'auto',
  scrollbarWidth: 'none',
  backgroundColor: theme.colors['fill-accent'],
  '& > *': { flexShrink: 0 },
}))

const ThreadMetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  maxWidth: '100%',
  color: theme.colors['text-xlight'],
}))

const StatusSC = styled.span<{ $attention: boolean }>(
  ({ theme, $attention }) => ({
    color: $attention ? theme.colors['text-warning-light'] : 'inherit',
  })
)

const GutterMarkSC = styled.span({ display: 'flex' })

// as wide as the pull request icon beside it, with or without a status
const ProgressSC = styled.span({
  display: 'flex',
  justifyContent: 'center',
  flexShrink: 0,
  width: 24,
})

const UnreadDotSC = styled.span(({ theme }) => ({
  width: 6,
  height: 6,
  borderRadius: '50%',
  flexShrink: 0,
  backgroundColor: theme.colors['icon-info'],
}))
