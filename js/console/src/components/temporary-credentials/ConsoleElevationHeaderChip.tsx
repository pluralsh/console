import {
  Chip,
  CloseIcon,
  Flex,
  IconFrame,
  Tooltip,
} from '@pluralsh/design-system'
import { TemporaryCredentialRequestFragment } from 'generated/graphql'
import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { PROFILE_TEMPORARY_CREDENTIALS_ABS_PATH } from 'routes/temporaryCredentialsRoutesConsts'

import { EndElevationConfirm } from './ClusterTemporaryCredentials'
import {
  formatCountdown,
  formatDeadline,
  stripJitPrefix,
  useConsoleElevations,
  useNow,
  useRefetchPermissions,
} from './temporaryCredentialUtils'

// shown in the app header while one of your temporary credentials elevates your console permissions
export function ConsoleElevationHeaderChips() {
  const { elevations, refetch } = useConsoleElevations()
  const refetchPermissions = useRefetchPermissions()

  // permissions drop once an elevation lapses, refresh what's on screen when one does
  const count = elevations.length
  const prevCount = useRef(count)

  useEffect(() => {
    if (count < prevCount.current) refetchPermissions()
    prevCount.current = count
  }, [count, refetchPermissions])

  return elevations.map((request) => (
    <ConsoleElevationHeaderChip
      key={request.id}
      request={request}
      onEnded={() => refetch()}
    />
  ))
}

function ConsoleElevationHeaderChip({
  request,
  onEnded,
}: {
  request: TemporaryCredentialRequestFragment
  onEnded: () => void
}) {
  const navigate = useNavigate()
  const now = useNow()
  const [confirming, setConfirming] = useState(false)
  const remaining = new Date(request.expiresAt ?? 0).getTime() - now

  if (remaining <= 0) return null

  return (
    <Flex
      align="center"
      gap="xxsmall"
    >
      <Tooltip
        placement="bottom"
        label={`Your console permissions include ${request.groupName} (${request.credential?.name ?? 'temporary credential'}) until ${formatDeadline(request.expiresAt)}.`}
      >
        <Chip
          size="small"
          severity="warning"
          clickable
          onClick={() => navigate(PROFILE_TEMPORARY_CREDENTIALS_ABS_PATH)}
          css={{ whiteSpace: 'nowrap' }}
        >
          Elevated · {stripJitPrefix(request.groupName)} ·{' '}
          {formatCountdown(remaining)}
        </Chip>
      </Tooltip>
      <IconFrame
        clickable
        size="small"
        icon={<CloseIcon />}
        tooltip="End elevation"
        onClick={() => setConfirming(true)}
      />
      <EndElevationConfirm
        request={request}
        open={confirming}
        onClose={() => setConfirming(false)}
        onEnded={onEnded}
      />
    </Flex>
  )
}
