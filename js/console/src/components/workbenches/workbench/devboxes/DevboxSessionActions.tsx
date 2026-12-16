import {
  CloseIcon,
  EditIcon,
  GitForkIcon,
  ICON_FRAME_ICON_SIZE,
  Input,
  ListBoxItem,
  Modal,
  PlayFilledIcon,
  TrashCanIcon,
  Button,
  Flex,
} from '@pluralsh/design-system'
import { ApolloError } from '@apollo/client'
import { GqlError } from 'components/utils/Alert'
import { Confirm } from 'components/utils/Confirm'
import { MoreMenu } from 'components/utils/MoreMenu'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { PrStatusIcon } from 'components/workbenches/common/WorkbenchJobPrIcon'
import {
  DevboxAgentType,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  DevboxPullRequestFragment,
  DevboxThreadFragment,
  PrStatus,
  useCloseDevboxThreadMutation,
  useDeleteDevboxThreadMutation,
  useForkDevboxThreadMutation,
  useRenameDevboxThreadMutation,
  useResumeDevboxThreadMutation,
} from 'generated/graphql'
import { ReactNode, useState } from 'react'
import { isUnsupportedError } from './devboxErrors'
import { isInstanceLive, isInstanceTerminal } from './devboxIdle'
import { agentLabel } from './devboxStartForm'
import {
  availableThreadActions,
  capabilitiesFor,
  DevboxThreadAction,
  threadTitle,
} from './devboxThreads'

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

// what can be done to each of an instance's sessions, for its SessionMenu, and
// the dialogs that takes
export function useSessionActions(
  instance: DevboxInstanceFragment,
  onOpen: (threadId: string) => void
) {
  const { popToast } = useSimpleToast()
  const agents = instance.devbox?.agents
  const [renaming, setRenaming] = useState<Nullable<DevboxThreadFragment>>(null)
  const [deleting, setDeleting] = useState<Nullable<DevboxThreadFragment>>(null)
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
            d.forkDevboxThread?.id && onOpen(d.forkDevboxThread.id),
          onError,
        })
      case 'close':
        return close({ variables, onError })
      case 'resume':
        return resume({ variables, onError })
    }
  }

  const actionsFor = (thread: DevboxThreadFragment) => {
    const actions = availableThreadActions(
      thread,
      capabilitiesFor(agents, thread.agent),
      thread.agent ? unsupported[thread.agent] : undefined
    )
    return {
      actions,
      // only renaming works without a running instance
      blocked: isInstanceLive(instance.status)
        ? []
        : actions.filter((a) => a !== 'rename'),
      onAction: (action: DevboxThreadAction) => run(thread, action),
    }
  }

  const dialogs = (
    <>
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
    </>
  )
  return { actionsFor, dialogs }
}

// a session's three-dot menu: its pull requests, then its actions
export function SessionMenu({
  prs,
  actions,
  blocked,
  instanceStatus,
  onAction,
}: {
  prs: DevboxPullRequestFragment[]
  actions: DevboxThreadAction[]
  // actions shown but not available right now
  blocked: DevboxThreadAction[]
  instanceStatus: DevboxInstanceStatus
  onAction?: (action: DevboxThreadAction) => void
}) {
  if (!actions.length && !prs.length) return null
  return (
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

function openPrLabel({ url }: DevboxPullRequestFragment) {
  const number = url.match(/\/(?:pull|pulls|merge_requests)\/(\d+)/)?.[1]
  return number ? `Open PR #${number}` : 'Open PR'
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

// why a session action can't run, worded by the instance's status
function blockedReason(status: DevboxInstanceStatus) {
  if (isInstanceTerminal(status)) return 'The instance has ended'
  if (status === DevboxInstanceStatus.Suspended)
    return 'Resume the instance first'
  return 'Available once the instance is running'
}
