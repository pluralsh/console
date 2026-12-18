import { Button, EmptyState, PlayFilledIcon } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import {
  DevboxInstanceStatus,
  useDevboxInstanceQuery,
  useResumeDevboxInstanceMutation,
} from 'generated/graphql'
import { ReactNode } from 'react'
import { isInstanceTerminal } from './devboxIdle'

// the empty, zero-data and unavailable state for every devbox panel tab;
// children are its actions, eg a button for the next step
export function DevboxUnavailable({
  title,
  message,
  children,
}: {
  title: string
  message: string
  children?: ReactNode
}) {
  return (
    <EmptyState
      message={title}
      description={message}
    >
      {children}
    </EmptyState>
  )
}

// something of the box's that failed to load: what and why, as on other pages.
// onRetry is for places with no refresh of their own
export function DevboxLoadError({
  what,
  error,
  onRetry,
  retrying,
}: {
  what: string
  error: Error
  onRetry?: () => void
  retrying?: boolean
}) {
  return (
    <GqlError
      header={`Failed to load ${what}`}
      error={error}
      action={
        onRetry && (
          <Button
            small
            secondary
            loading={retrying}
            onClick={onRetry}
          >
            Try again
          </Button>
        )
      }
    />
  )
}

// a tab of an instance that isn't running, worded by why: starting up, suspended
// (with its resume button) or ended. `action` finishes "Resume it to …", eg
// "browse its files"
export function DevboxNotRunning({
  instanceId,
  action,
}: {
  instanceId: string
  action: string
}) {
  const { popToast } = useSimpleToast()
  const { data } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const [resume, { loading }] = useResumeDevboxInstanceMutation({
    variables: { id: instanceId },
    onError: (e) => popToast({ content: e.message, severity: 'danger' }),
  })
  const status = data?.devboxInstance?.status

  if (status === DevboxInstanceStatus.Suspended)
    return (
      <DevboxUnavailable
        title="Instance is suspended"
        message={`Resume it to ${action}.`}
      >
        <Button
          small
          secondary
          startIcon={<PlayFilledIcon />}
          loading={loading}
          onClick={() => resume()}
        >
          Resume
        </Button>
      </DevboxUnavailable>
    )
  if (isInstanceTerminal(status))
    return (
      <DevboxUnavailable
        title="Instance has ended"
        message="Start a new instance to keep working."
      />
    )
  return (
    <DevboxUnavailable
      title="Instance is starting"
      message={`You can ${action} once it's running.`}
    />
  )
}
