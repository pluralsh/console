import { Chip, ChipSeverity } from '@pluralsh/design-system'
import { useApolloClient } from '@apollo/client'
import {
  TemporaryCredentialDecision,
  TemporaryCredentialRequestFragment,
  TemporaryCredentialRequestStatus,
  TemporaryCredentialTarget,
  useTemporaryCredentialRequestsQuery,
} from 'generated/graphql'
import {
  useCallback,
  useEffect,
  useMemo,
  useState,
  useSyncExternalStore,
} from 'react'
import { formatDateTime } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'

import {
  getTemporaryClusterCredentialsSnapshot,
  subscribeTemporaryClusterCredentials,
} from 'helpers/temporaryCredentialStore'

// a temporary credential's group always carries this prefix, see the TemporaryCredential schema
export const JIT_GROUP_PREFIX = 'plrl:jit:'

// a credential's cluster tags as sorted name/value pairs
export function credentialTagEntries(
  tags: Nullable<Record<string, unknown>>
): { name: string; value: string }[] {
  return Object.entries(tags ?? {})
    .map(([name, value]) => ({ name, value: String(value ?? '') }))
    .sort((a, b) => a.name.localeCompare(b.name))
}

export function formatCredentialTags(tags: Nullable<Record<string, unknown>>) {
  return credentialTagEntries(tags)
    .map(({ name, value }) => `${name}: ${value}`)
    .join(', ')
}

export const TARGET_LABEL: Record<TemporaryCredentialTarget, string> = {
  [TemporaryCredentialTarget.Kubernetes]: 'Kubernetes',
  [TemporaryCredentialTarget.Console]: 'Console',
}

// a credential's targets, kubernetes when unset as on the server
export function credentialTargets(
  credential: Nullable<{
    targets?: Nullable<Nullable<TemporaryCredentialTarget>[]>
  }>
): TemporaryCredentialTarget[] {
  const targets = (credential?.targets ?? []).filter(
    (t): t is TemporaryCredentialTarget => !!t
  )

  return targets.length > 0 ? targets : [TemporaryCredentialTarget.Kubernetes]
}

export function formatTargets(
  credential: Nullable<{
    targets?: Nullable<Nullable<TemporaryCredentialTarget>[]>
  }>
) {
  return credentialTargets(credential)
    .map((t) => TARGET_LABEL[t])
    .join(' + ')
}

export const targetsConsole = (
  credential: Nullable<{
    targets?: Nullable<Nullable<TemporaryCredentialTarget>[]>
  }>
) =>
  !!credential &&
  credentialTargets(credential).includes(TemporaryCredentialTarget.Console)

export const targetsKubernetes = (
  credential: Nullable<{
    targets?: Nullable<Nullable<TemporaryCredentialTarget>[]>
  }>
) =>
  !!credential &&
  credentialTargets(credential).includes(TemporaryCredentialTarget.Kubernetes)

export const stripJitPrefix = (groupName: string) =>
  groupName.startsWith(JIT_GROUP_PREFIX)
    ? groupName.slice(JIT_GROUP_PREFIX.length)
    : groupName

// the current user's activated requests whose credential elevates console permissions, soonest expiry first.
// Polls modestly, and drops ones that expire in between polls
export function useConsoleElevations() {
  const { data, refetch } = useTemporaryCredentialRequestsQuery({
    variables: {
      status: TemporaryCredentialRequestStatus.Fulfilled,
      live: true,
    },
    fetchPolicy: 'cache-and-network',
    pollInterval: 30_000,
  })
  const now = useNow(5_000)
  const elevations = useMemo(
    () =>
      mapExistingNodes(data?.temporaryCredentialRequests)
        .filter(
          (r) =>
            targetsConsole(r.credential) &&
            !!r.expiresAt &&
            new Date(r.expiresAt).getTime() > now
        )
        .sort(
          (a, b) =>
            new Date(a.expiresAt ?? 0).getTime() -
            new Date(b.expiresAt ?? 0).getTime()
        ),
    [data?.temporaryCredentialRequests, now]
  )

  return { elevations, refetch }
}

// console permissions are checked per request, so refetching what's on screen picks up a granted or dropped
// elevation (the server may cache them for up to 30s)
export function useRefetchPermissions() {
  const client = useApolloClient()

  return useCallback(
    () => client.refetchQueries({ include: 'active' }).catch(() => {}),
    [client]
  )
}

export function useTemporaryClusterCredentials() {
  return useSyncExternalStore(
    subscribeTemporaryClusterCredentials,
    getTemporaryClusterCredentialsSnapshot
  )
}

// the current time, ticking every `intervalMs` while `enabled`
export function useNow(intervalMs = 1000, enabled = true) {
  const [now, setNow] = useState(() => Date.now())

  useEffect(() => {
    if (!enabled) return
    const timer = setInterval(() => setNow(Date.now()), intervalMs)

    return () => clearInterval(timer)
  }, [enabled, intervalMs])

  return now
}

// mm:ss, or h:mm:ss past an hour
export function formatCountdown(ms: number) {
  const total = Math.max(0, Math.floor(ms / 1000))
  const hours = Math.floor(total / 3600)
  const minutes = Math.floor((total % 3600) / 60)
  const seconds = total % 60
  const pad = (n: number) => String(n).padStart(2, '0')

  return hours > 0
    ? `${hours}:${pad(minutes)}:${pad(seconds)}`
    : `${pad(minutes)}:${pad(seconds)}`
}

export function approvalCounts(
  request: Pick<TemporaryCredentialRequestFragment, 'approvals'>
) {
  const approvals = request.approvals ?? []

  return {
    approved: approvals.filter(
      (a) => a?.decision === TemporaryCredentialDecision.Approve
    ).length,
    denied: approvals.filter(
      (a) => a?.decision === TemporaryCredentialDecision.Deny
    ).length,
  }
}

// the deadline of a request's current step, and what happens at it
export function requestDeadline(
  request: Pick<
    TemporaryCredentialRequestFragment,
    'status' | 'pendingExpiresAt' | 'approvalExpiresAt' | 'expiresAt'
  >
): { label: string; at: Nullable<string> } | undefined {
  switch (request.status) {
    case TemporaryCredentialRequestStatus.Pending:
      return {
        label: 'Lapses if not approved by',
        at: request.pendingExpiresAt,
      }
    case TemporaryCredentialRequestStatus.Approved:
      return { label: 'Fetch or activate by', at: request.approvalExpiresAt }
    case TemporaryCredentialRequestStatus.Fulfilled:
      return { label: 'Expires', at: request.expiresAt }
    default:
      return undefined
  }
}

export function formatDeadline(at: Nullable<string>) {
  return at ? formatDateTime(at, 'MMM D, h:mm a') : '-'
}

const STATUS_SEVERITY: Record<TemporaryCredentialRequestStatus, ChipSeverity> =
  {
    [TemporaryCredentialRequestStatus.Pending]: 'warning',
    [TemporaryCredentialRequestStatus.Approved]: 'success',
    [TemporaryCredentialRequestStatus.Denied]: 'danger',
    [TemporaryCredentialRequestStatus.Fulfilled]: 'info',
    [TemporaryCredentialRequestStatus.Cancelled]: 'neutral',
  }

const STATUS_LABEL: Record<TemporaryCredentialRequestStatus, string> = {
  [TemporaryCredentialRequestStatus.Pending]: 'Pending',
  [TemporaryCredentialRequestStatus.Approved]: 'Approved',
  [TemporaryCredentialRequestStatus.Denied]: 'Denied',
  [TemporaryCredentialRequestStatus.Fulfilled]: 'Fetched',
  [TemporaryCredentialRequestStatus.Cancelled]: 'Cancelled',
}

export function RequestStatusChip({
  request,
}: {
  request: Pick<TemporaryCredentialRequestFragment, 'status' | 'expired'> &
    Partial<Pick<TemporaryCredentialRequestFragment, 'credential'>>
}) {
  // an activated console elevation has nothing to fetch
  const activeLabel =
    request.status === TemporaryCredentialRequestStatus.Fulfilled &&
    !targetsKubernetes(request.credential) &&
    !!request.credential
      ? 'Active'
      : undefined

  if (request.expired)
    return (
      <Chip
        size="small"
        severity="neutral"
      >
        {request.status === TemporaryCredentialRequestStatus.Fulfilled
          ? 'Expired'
          : `${STATUS_LABEL[request.status]} · lapsed`}
      </Chip>
    )

  return (
    <Chip
      size="small"
      severity={STATUS_SEVERITY[request.status]}
    >
      {activeLabel ?? STATUS_LABEL[request.status]}
    </Chip>
  )
}
