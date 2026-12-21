import { Flyover, KeyIcon, Tooltip } from '@pluralsh/design-system'
import { ChatOptionPill } from 'components/ai/chatbot/input/ChatInput'
import { useTemporaryCredentialsQuery } from 'generated/graphql'
import { useEffect, useState } from 'react'
import { formatDateTime } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'

import { ConsoleTemporaryCredentials } from './ConsoleTemporaryCredentials'
import {
  targetsConsole,
  useConsoleElevations,
} from './temporaryCredentialUtils'

// a workbench prompt action: without a live console elevation it opens the request/activate flow in a flyover,
// so the prompt isn't lost, and with one it toggles running the job under it
export function WorkbenchTemporaryCredentialButton({
  elevated,
  onElevatedChange,
  disabled,
}: {
  elevated: boolean
  onElevatedChange: (elevated: boolean) => void
  disabled?: boolean
}) {
  const [open, setOpen] = useState(false)
  // the one lasting longest
  const elevation = useConsoleElevations().elevations.at(-1)
  const { data, error } = useTemporaryCredentialsQuery({
    variables: { requestable: true },
    fetchPolicy: 'cache-and-network',
  })
  // there's no server side filter by target, so this reads a page and filters it
  const requestable =
    !error && mapExistingNodes(data?.temporaryCredentials).some(targetsConsole)

  // an elevation lapsing or ending turns the toggle off with it
  useEffect(() => {
    if (!elevation && elevated) onElevatedChange(false)
  }, [elevation, elevated, onElevatedChange])

  if (!elevation && !requestable) return null

  const until = elevation ? formatDateTime(elevation.expiresAt, 'HH:mm') : ''
  const label = !elevation
    ? 'Temporary credentials'
    : elevated
      ? `Running with ${elevation.groupName} until ${until}`
      : `Run with ${elevation.groupName} (until ${until})`

  return (
    <>
      <Tooltip
        label={label}
        placement="top"
      >
        <ChatOptionPill
          showArrow={false}
          disabled={disabled}
          fillLevel={1}
          severity={elevated ? 'warning' : undefined}
          aria-label={label}
          aria-pressed={elevation ? elevated : undefined}
          onClick={() =>
            elevation ? onElevatedChange(!elevated) : setOpen(true)
          }
          css={{
            width: 32,
            height: 32,
            justifyContent: 'center',
            padding: 0,
            flexShrink: 0,
          }}
        >
          <KeyIcon
            size={12}
            color={elevated ? 'icon-warning' : undefined}
          />
        </ChatOptionPill>
      </Tooltip>
      <Flyover
        open={open}
        onClose={() => setOpen(false)}
        header="Temporary credentials"
        width="min(640px, 100%)"
        minWidth={360}
      >
        {open && <ConsoleTemporaryCredentials />}
      </Flyover>
    </>
  )
}
