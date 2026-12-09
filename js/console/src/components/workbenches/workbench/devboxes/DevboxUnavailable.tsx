import { Button, EmptyState, PlayFilledIcon } from '@pluralsh/design-system'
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
