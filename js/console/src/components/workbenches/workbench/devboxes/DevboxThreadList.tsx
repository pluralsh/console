import {
  Button,
  Chip,
  CloseIcon,
  EditIcon,
  Flex,
  GitForkIcon,
  ICON_FRAME_ICON_SIZE,
  Input,
  ListBoxItem,
  Modal,
  PlayFilledIcon,
  TrashCanIcon,
} from '@pluralsh/design-system'
import { WorkbenchEmptyText } from 'components/workbenches/common/WorkbenchEmptyState'
import {
  DetailsListAgeSC,
  DetailsListItem,
  DetailsStatusGutter,
} from 'components/workbenches/common/WorkbenchDetailsView'
import {
  PrStatusIcon,
  WorkbenchJobPrIcon,
} from 'components/workbenches/common/WorkbenchJobPrIcon'
import { ApolloError } from '@apollo/client'
import { QuickFilterChip } from 'components/workbenches/common/QuickFilterChip'
import { GqlError } from 'components/utils/Alert'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { Confirm } from 'components/utils/Confirm'
import { MoreMenu } from 'components/utils/MoreMenu'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { TRUNCATE } from 'components/utils/truncate'
import { CaptionP } from 'components/utils/typography/Text'
import {
  DevboxAgentType,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  DevboxPullRequestFragment,
  DevboxThreadFragment,
  DevboxThreadStage,
  PrStatus,
  useCloseDevboxThreadMutation,
  useDeleteDevboxThreadMutation,
  useDevboxImportableSessionsQuery,
  useForkDevboxThreadMutation,
  useImportDevboxThreadMutation,
  useRenameDevboxThreadMutation,
  useResumeDevboxThreadMutation,
} from 'generated/graphql'
import { ComponentProps, ReactNode, useMemo, useState } from 'react'
import styled from 'styled-components'
import { formatShortAge, fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { isUnsupportedError } from './devboxErrors'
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
  availableThreadActions,
  buildThreadTree,
  capabilitiesFor,
  DevboxThreadAction,
  DevboxThreadNode,
  DevboxThreadState,
  groupThreadsByStage,
  threadState,
  threadTitle,
} from './devboxThreads'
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
function rowStatus(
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

const ACTION_LABELS: Record<DevboxThreadAction, string> = {
  rename: 'Rename',
  fork: 'Fork',
  close: 'Close',
  resume: 'Resume',
  delete: 'Delete',
}

const ACTION_ICONS: Record<DevboxThreadAction, ReactNode> = {
  rename: <EditIcon size={ICON_FRAME_ICON_SIZE.small} />,
  fork: <GitForkIcon size={ICON_FRAME_ICON_SIZE.small} />,
  close: <CloseIcon size={ICON_FRAME_ICON_SIZE.small} />,
  resume: <PlayFilledIcon size={ICON_FRAME_ICON_SIZE.small} />,
  delete: (
    <TrashCanIcon
      size={ICON_FRAME_ICON_SIZE.small}
      color="icon-danger"
    />
  ),
}

export function DevboxThreadList({
  instance,
  timeline,
  selectedThreadId,
  onSelect,
  disabled,
}: {
  instance: DevboxInstanceFragment
  timeline?: DevboxTimelineStore
  selectedThreadId: Nullable<string>
  onSelect: (threadId: string) => void
  disabled?: boolean
}) {
  const { popToast } = useSimpleToast()
  const agents = instance.devbox?.agents
  // threads sort by last activity, which two busy ones keep trading
  const tree = useStableOrder(buildThreadTree(instance.threads))
  const interactions = attributeInteractions(
    (instance.interactions ?? []).filter(isNonNullable),
    (instance.threads ?? []).filter(isNonNullable),
    timeline
  )
  const stateOf = (thread: DevboxThreadFragment) =>
    threadState(thread, pendingInteractionsFor(thread, interactions))
  const unread = useUnreadThreads(
    (instance.threads ?? []).filter(isNonNullable),
    selectedThreadId
  )
  const { pullRequests } = useDevboxPullRequests(instance.id)
  const threadPrs = useMemo(
    () => pullRequestsByThread(pullRequests),
    [pullRequests]
  )
  const [renaming, setRenaming] = useState<Nullable<DevboxThreadFragment>>(null)
  const [deleting, setDeleting] = useState<Nullable<DevboxThreadFragment>>(null)
  const [filter, setFilter] = useState<'all' | DevboxThreadStage>('all')
  // per agent: actions that came back UNSUPPORTED at runtime
  const [unsupported, setUnsupported] = useState<
    Partial<Record<DevboxAgentType, Set<DevboxThreadAction>>>
  >({})

  const onActionError =
    (thread: DevboxThreadFragment, action: DevboxThreadAction) =>
    (error: ApolloError) => {
      if (isUnsupportedError(error) && thread.agent) {
        const agent = thread.agent
        setUnsupported((u) => ({
          ...u,
          [agent]: new Set([...(u[agent] ?? []), action]),
        }))
        popToast({
          content: `${agentLabel(agent)} doesn't support ${action} here`,
          severity: 'info',
        })
      } else popToast({ content: error.message, severity: 'danger' })
    }

  const [fork] = useForkDevboxThreadMutation()
  const [close] = useCloseDevboxThreadMutation()
  const [resume] = useResumeDevboxThreadMutation()
  const [del, delState] = useDeleteDevboxThreadMutation()

  const run = (thread: DevboxThreadFragment, action: DevboxThreadAction) => {
    const variables = { id: thread.id }
    const onError = onActionError(thread, action)
    switch (action) {
      case 'rename':
        return setRenaming(thread)
      case 'delete':
        return setDeleting(thread)
      case 'fork':
        return fork({
          variables: { ...variables, title: `${threadTitle(thread)} (fork)` },
          onCompleted: (d) =>
            d.forkDevboxThread?.id && onSelect(d.forkDevboxThread.id),
          onError,
        })
      case 'close':
        return close({ variables, onError })
      case 'resume':
        return resume({ variables, onError })
    }
  }

  if (!tree.length)
    return <WorkbenchEmptyText>No sessions yet</WorkbenchEmptyText>

  const renderThread = (thread: DevboxThreadNode) => {
    const actions = availableThreadActions(
      thread,
      capabilitiesFor(agents, thread.agent),
      thread.agent ? unsupported[thread.agent] : undefined
    )
    // only renaming works without a running instance
    const blocked: DevboxThreadAction[] = disabled
      ? actions.filter((a) => a !== 'rename')
      : []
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
          actions={actions}
          blocked={blocked}
          onAction={(action) => run(thread, action)}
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
  const groups = ended ? [] : groupThreadsByStage(tree)
  // a filter whose last session moved on falls back to all
  const activeFilter = groups.some((g) => g.stage === filter) ? filter : 'all'

  return (
    <ListSC>
      {groups.length > 1 && (
        <FiltersSC>
          <QuickFilterChip
            label="All"
            severity="neutral"
            count={tree.length}
            active={activeFilter === 'all'}
            onClick={() => setFilter('all')}
          />
          {groups.map(({ stage, threads }) => (
            <QuickFilterChip
              key={stage}
              label={STAGE_FILTERS[stage].label}
              severity={STAGE_FILTERS[stage].severity}
              count={threads.length}
              active={activeFilter === stage}
              onClick={() => setFilter(stage)}
            />
          ))}
        </FiltersSC>
      )}
      {(ended
        ? tree
        : groups
            .filter((g) => activeFilter === 'all' || g.stage === activeFilter)
            .flatMap((g) => g.threads)
      ).map(renderThread)}
      {renaming && (
        <RenameThreadModal
          thread={renaming}
          onClose={() => setRenaming(null)}
        />
      )}
      <Confirm
        open={!!deleting}
        close={() => setDeleting(null)}
        destructive
        label="Delete"
        title="Delete session"
        text={`Delete "${deleting ? threadTitle(deleting) : ''}"? Its transcript stays archived for audit but disappears from the instance.`}
        loading={delState.loading}
        error={delState.error}
        submit={() =>
          deleting &&
          del({
            variables: { id: deleting.id },
            onCompleted: () => setDeleting(null),
            onError: (e) => {
              if (isUnsupportedError(e)) {
                onActionError(deleting, 'delete')(e)
                setDeleting(null)
              }
            },
          })
        }
      />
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
  return (
    <DetailsListItem
      nested={nested}
      selected={selected}
      onSelect={onSelect}
      gutter={
        running ? (
          <GutterMarkSC
            role="img"
            aria-label="Running"
          >
            <DetailsStatusGutter status="running" />
          </GutterMarkSC>
        ) : unread ? (
          <UnreadDotSC
            role="img"
            aria-label="Unread"
          />
        ) : null
      }
      title={threadTitle(thread)}
      subtitle={
        status && !running ? (
          <StatusSC $attention={status.tone === 'attention'}>
            {status.label}
          </StatusSC>
        ) : nested ? (
          'Subagent'
        ) : (
          agentLabel(thread.agent)
        )
      }
      end={
        <>
          {prs.length > 0 && (
            <WorkbenchJobPrIcon
              pullRequests={prs}
              status={pullRequestsStatus(prs)}
            />
          )}
          <DetailsListAgeSC>
            {formatShortAge(thread.lastActivityAt)}
          </DetailsListAgeSC>
        </>
      }
      actions={
        actions.length + prs.length > 0 && (
          <MoreMenu
            triggerProps={{ size: 'small' }}
            // ListBoxItem's disabled only greys it out; this blocks selecting it
            disabledKeys={blocked}
            onSelectionChange={(key) => {
              const pr = prs.find(({ id }) => id === key)
              if (pr) window.open(pr.url, '_blank', 'noopener,noreferrer')
              else if (!blocked.includes(key)) onAction?.(key)
            }}
          >
            {[
              ...prs.map((pr) => (
                <ListBoxItem
                  key={pr.id}
                  label={openPrLabel(pr)}
                  leftContent={
                    <PrStatusIcon
                      status={pr.status ?? PrStatus.Open}
                      size={ICON_FRAME_ICON_SIZE.small}
                    />
                  }
                />
              )),
              ...actions.map((action) => {
                const isBlocked = blocked.includes(action)
                return (
                  <ListBoxItem
                    key={action}
                    label={ACTION_LABELS[action]}
                    leftContent={ACTION_ICONS[action]}
                    destructive={action === 'delete'}
                    disabled={isBlocked}
                    description={
                      isBlocked ? blockedReason(instanceStatus) : undefined
                    }
                  />
                )
              }),
            ]}
          </MoreMenu>
        )
      }
    />
  )
}

function openPrLabel({ url }: DevboxPullRequestFragment) {
  const number = url.match(/\/(?:pull|pulls|merge_requests)\/(\d+)/)?.[1]
  return number ? `Open PR #${number}` : 'Open PR'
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

function RenameThreadModal({
  thread,
  onClose,
}: {
  thread: DevboxThreadFragment
  onClose: () => void
}) {
  const [title, setTitle] = useState(threadTitle(thread))
  const [rename, { loading, error }] = useRenameDevboxThreadMutation({
    onCompleted: onClose,
  })
  return (
    <Modal
      open
      onClose={onClose}
      header="Rename session"
      actions={
        <Flex gap="small">
          <Button
            secondary
            onClick={onClose}
          >
            Cancel
          </Button>
          <Button
            loading={loading}
            disabled={!title.trim()}
            onClick={() =>
              rename({ variables: { id: thread.id, title: title.trim() } })
            }
          >
            Rename
          </Button>
        </Flex>
      }
    >
      {error && <GqlError error={error} />}
      <Input
        value={title}
        onChange={(e) => setTitle(e.currentTarget.value)}
      />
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

const UnreadDotSC = styled.span(({ theme }) => ({
  width: 6,
  height: 6,
  borderRadius: '50%',
  flexShrink: 0,
  backgroundColor: theme.colors['icon-info'],
}))

// why a session action can't run, worded by the instance's status
function blockedReason(status: DevboxInstanceStatus) {
  if (isInstanceTerminal(status)) return 'The instance has ended'
  if (status === DevboxInstanceStatus.Suspended)
    return 'Resume the instance first'
  return 'Available once the instance is running'
}
