import { Callout } from '@pluralsh/design-system'
import { DevboxInstanceFragment } from 'generated/graphql'
import { useState } from 'react'
import styled from 'styled-components'
import { dayjsExtended as dayjs, formatDateTime } from 'utils/datetime'

// a crash is news while it's recent: past this it's no longer why anything
// looks off, so the notice goes away on its own
export const CRASH_NOTICE_HOURS = 6

const dismissKey = (instanceId: string) =>
  `devbox-crash-dismissed:${instanceId}`

const dismissedCrash = (instanceId: string) => {
  try {
    return localStorage.getItem(dismissKey(instanceId))
  } catch {
    return null
  }
}

const rememberDismissed = (instanceId: string, crashedAt: string) => {
  try {
    localStorage.setItem(dismissKey(instanceId), crashedAt)
  } catch {
    // still hidden for this view
  }
}

export function crashNoticeVisible(
  crashedAt: Nullable<string>,
  dismissed: Nullable<string>,
  now = new Date()
) {
  if (!crashedAt || dismissed === crashedAt) return false
  return dayjs(now).diff(crashedAt, 'hour', true) < CRASH_NOTICE_HOURS
}

// tells whoever opens the box that it crashed (out of memory, say) and was
// restored to its last snapshot, so work since then is gone. Dismissing hides
// that crash only; a later one shows again.
export function DevboxCrashNotice({
  instance,
}: {
  instance: Pick<DevboxInstanceFragment, 'id' | 'crashedAt' | 'crashReason'>
}) {
  const [dismissed, setDismissed] = useState(() => dismissedCrash(instance.id))
  const { crashedAt, crashReason } = instance
  if (!crashNoticeVisible(crashedAt, dismissed)) return null

  const outOfMemory = /memory/i.test(crashReason ?? '')
  const dismiss = () => {
    rememberDismissed(instance.id, crashedAt ?? '')
    setDismissed(crashedAt ?? null)
  }

  return (
    <NoticeSC>
      <Callout
        severity="warning"
        size="compact"
        title={
          outOfMemory
            ? 'This box ran out of memory and was restored'
            : 'This box crashed and was restored'
        }
        closeable
        onClose={dismiss}
      >
        {`At ${formatDateTime(crashedAt)}, the box ${
          outOfMemory
            ? 'used more memory than it has'
            : `crashed (${crashReason || 'no reason given'})`
        } and was restored to its last snapshot, so work since then was lost. ${
          outOfMemory
            ? 'Run memory-hungry jobs one at a time, or ask for a bigger box.'
            : ''
        }`.trim()}
      </Callout>
    </NoticeSC>
  )
}

export function DevboxCloneNotice({ reason }: { reason: Nullable<string> }) {
  if (reason !== 'Clone failed' && !reason?.startsWith('Clone failed: '))
    return null

  return (
    <NoticeSC>
      <Callout
        severity="warning"
        size="compact"
        title={reason}
      >
        You can still work with the other repositories. Check repository access
        and network connectivity before retrying the clone.
      </Callout>
    </NoticeSC>
  )
}

const NoticeSC = styled.div(({ theme }) => ({
  flexShrink: 0,
  padding: `${theme.spacing.small} ${theme.spacing.large} 0`,
}))
