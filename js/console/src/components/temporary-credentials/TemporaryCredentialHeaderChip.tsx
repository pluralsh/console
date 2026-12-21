import {
  Chip,
  CloseIcon,
  Flex,
  IconFrame,
  Tooltip,
} from '@pluralsh/design-system'
import { TemporaryCredentialRequestFragment } from 'generated/graphql'
import {
  clearTemporaryClusterCredential,
  TemporaryClusterCredential,
} from 'helpers/temporaryCredentialStore'
import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { PROFILE_TEMPORARY_CREDENTIALS_ABS_PATH } from 'routes/temporaryCredentialsRoutesConsts'

import { EndElevationConfirm } from './ClusterTemporaryCredentials'
import {
  formatCountdown,
  formatDeadline,
  useConsoleElevations,
  useNow,
  useRefetchPermissions,
  useTemporaryClusterCredentials,
} from './temporaryCredentialUtils'

// one chip per active temporary credential of yours, in the app header
export function TemporaryCredentialHeaderChips() {
  const { elevations: requests, refetch } = useConsoleElevations()
  const dashboard = useTemporaryClusterCredentials()
  const refetchPermissions = useRefetchPermissions()

  // permissions drop once a credential lapses, refresh what's on screen when one does
  const count = requests.length
  const prevCount = useRef(count)

  useEffect(() => {
    if (count < prevCount.current) refetchPermissions()
    prevCount.current = count
  }, [count, refetchPermissions])

  // the dashboard holds at most one token per cluster, from one specific request: match on that, not the cluster.
  // A token whose request we can't see (it's still loading, say) keeps a chip of its own
  const unmatched = dashboard.filter(
    (c) => !requests.some((r) => r.id === c.requestId)
  )

  return (
    <>
      {requests.map((request) => (
        <RequestChip
          key={request.id}
          request={request}
          dashboard={dashboard.find((c) => c.requestId === request.id)}
          onEnded={() => refetch()}
        />
      ))}
      {unmatched.map((credential) => (
        <DashboardChip
          key={credential.clusterId}
          credential={credential}
        />
      ))}
    </>
  )
}

function RequestChip({
  request,
  dashboard,
  onEnded,
}: {
  request: TemporaryCredentialRequestFragment
  dashboard: Nullable<TemporaryClusterCredential>
  onEnded: () => void
}) {
  const navigate = useNavigate()
  const now = useNow()
  const [confirming, setConfirming] = useState(false)
  const remaining = new Date(request.expiresAt ?? 0).getTime() - now
  const cluster = request.cluster?.name ?? dashboard?.clusterName

  if (remaining <= 0) return null

  return (
    <Flex
      align="center"
      gap="xxsmall"
    >
      <Tooltip
        placement="bottom"
        label={`${request.groupName} applies to your permissions${cluster ? ` and ${cluster}'s Kubernetes access` : ''}${dashboard ? ', and the dashboard uses it there' : ''} until ${formatDeadline(request.expiresAt)}.`}
      >
        <Chip
          size="small"
          severity="warning"
          clickable
          onClick={() => navigate(PROFILE_TEMPORARY_CREDENTIALS_ABS_PATH)}
          css={{ whiteSpace: 'nowrap' }}
        >
          Temporary credential · {cluster ? `${cluster} · ` : ''}
          {request.groupName} · expires in {formatCountdown(remaining)}
        </Chip>
      </Tooltip>
      <IconFrame
        clickable
        size="small"
        icon={<CloseIcon />}
        tooltip="End this temporary credential"
        onClick={() => setConfirming(true)}
      />
      <EndElevationConfirm
        request={request}
        open={confirming}
        onClose={() => setConfirming(false)}
        onEnded={() => {
          // only this request's token, never another active credential's on the same cluster
          if (dashboard) clearTemporaryClusterCredential(dashboard.clusterId)
          onEnded()
        }}
      />
    </Flex>
  )
}

function DashboardChip({
  credential,
}: {
  credential: TemporaryClusterCredential
}) {
  const now = useNow()
  const cluster = credential.clusterName ?? credential.clusterId

  return (
    <Flex
      align="center"
      gap="xxsmall"
    >
      <Chip
        size="small"
        severity="warning"
        css={{ whiteSpace: 'nowrap' }}
      >
        Temporary credential · {cluster} · {credential.groupName} · expires in{' '}
        {formatCountdown(credential.expiresAt - now)}
      </Chip>
      <IconFrame
        clickable
        size="small"
        icon={<CloseIcon />}
        tooltip="Stop using it in the dashboard"
        onClick={() => clearTemporaryClusterCredential(credential.clusterId)}
      />
    </Flex>
  )
}
