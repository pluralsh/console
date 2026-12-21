import { Flyover, KeyIcon, Tooltip } from '@pluralsh/design-system'
import { ChatOptionPill } from 'components/ai/chatbot/input/ChatInput'
import { useTemporaryCredentialsQuery } from 'generated/graphql'
import { useEffect, useState } from 'react'
import { formatDateTime } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'

import { ConsoleTemporaryCredentials } from './ConsoleTemporaryCredentials'
import { useConsoleElevations } from './temporaryCredentialUtils'

// a workbench prompt action: without a live console elevation it opens the request/activate flow in a flyover,
// so the prompt isn't lost, and with one it toggles running the job under it
export function WorkbenchTemporaryCredentialButton({
  elevationId,
  onElevationChange,
  disabled,
}: {
  // the live fulfilled request the job runs under, if toggled on
  elevationId: Nullable<string>
  onElevationChange: (elevationId: Nullable<string>) => void
  disabled?: boolean
}) {
  const [open, setOpen] = useState(false)
  // the one lasting longest
  const elevation = useConsoleElevations().elevations.at(-1)
  const { data, error } = useTemporaryCredentialsQuery({
    variables: { requestable: true, first: 1 },
    fetchPolicy: 'cache-and-network',
  })
  const requestable =
    !error && mapExistingNodes(data?.temporaryCredentials).length > 0
  const elevated = !!elevation && elevationId === elevation.id

  // the toggle follows the elevation it names: off once that one lapses or ends, or another takes over
  useEffect(() => {
    if (elevationId && !elevated) onElevationChange(null)
  }, [elevationId, elevated, onElevationChange])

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
            elevation
              ? onElevationChange(elevated ? null : elevation.id)
              : setOpen(true)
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
