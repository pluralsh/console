import {
  Callout,
  Chip,
  ChipSeverity,
  Code,
  Flex,
} from '@pluralsh/design-system'
import { CaptionP } from 'components/utils/typography/Text'
import {
  WorkbenchMcpApprovalDelivery,
  WorkbenchMcpApprovalFragment,
  WorkbenchMcpApprovalStatus,
} from 'generated/graphql'
import { isEmpty } from 'lodash'
import { useEffect } from 'react'

// how often an approval is refetched while it can still change, so a decision made elsewhere (the approval page, the
// devbox card, or expiry) and the approved call's outcome show up
const MCP_APPROVAL_POLL_INTERVAL = 5_000

const STATUS_SEVERITY: Record<WorkbenchMcpApprovalStatus, ChipSeverity> = {
  [WorkbenchMcpApprovalStatus.Pending]: 'warning',
  [WorkbenchMcpApprovalStatus.Approved]: 'success',
  [WorkbenchMcpApprovalStatus.Denied]: 'danger',
  [WorkbenchMcpApprovalStatus.Expired]: 'neutral',
}

export const isMcpApprovalPending = (
  approval: Nullable<Pick<WorkbenchMcpApprovalFragment, 'status'>>
) => approval?.status === WorkbenchMcpApprovalStatus.Pending

// approved, and console hasn't finished running the call yet
export const isMcpApprovalRunning = (
  approval: Nullable<
    Pick<WorkbenchMcpApprovalFragment, 'status' | 'executedAt'>
  >
) =>
  approval?.status === WorkbenchMcpApprovalStatus.Approved &&
  !approval.executedAt

type PolledApproval = Pick<
  WorkbenchMcpApprovalFragment,
  'status' | 'executedAt' | 'deliveredAt' | 'thread'
> &
  Partial<Pick<WorkbenchMcpApprovalFragment, 'deliveryError'>>

// a thread-backed approval's outcome reaches the thread after it's decided or run (the handoff waits on the MCP call
// first), so it isn't settled until it's delivered.  an expiry is never delivered, and once delivery has failed the
// card shows why rather than waiting on the retries
const isMcpApprovalDelivering = (approval: Nullable<PolledApproval>) =>
  !!approval?.thread &&
  !approval.deliveredAt &&
  !approval.deliveryError &&
  approval.status !== WorkbenchMcpApprovalStatus.Expired &&
  !isMcpApprovalPending(approval) &&
  !isMcpApprovalRunning(approval)

// keeps polling until the approval is settled: decided, run if approved, and delivered to its thread if it has one
export const mcpApprovalPollInterval = (approval: Nullable<PolledApproval>) =>
  !approval ||
  isMcpApprovalPending(approval) ||
  isMcpApprovalRunning(approval) ||
  isMcpApprovalDelivering(approval)
    ? MCP_APPROVAL_POLL_INTERVAL
    : 0

// polls an approval while it can still change: until it's decided, run, and delivered, since console records the
// outcome and hands it to the thread after the decision
export function useMcpApprovalPolling(
  approval: Nullable<PolledApproval>,
  startPolling: (interval: number) => void,
  stopPolling: () => void
) {
  const interval = mcpApprovalPollInterval(approval)
  useEffect(() => {
    if (interval) startPolling(interval)
    else stopPolling()
    return () => stopPolling()
  }, [interval, startPolling, stopPolling])
}

export function McpApprovalStatusChip({
  approval,
  size = 'small',
}: {
  approval: Pick<WorkbenchMcpApprovalFragment, 'status' | 'approver'>
  size?: 'small' | 'medium'
}) {
  const { status, approver } = approval
  const decided =
    status === WorkbenchMcpApprovalStatus.Approved ||
    status === WorkbenchMcpApprovalStatus.Denied
  return (
    <Chip
      size={size}
      severity={STATUS_SEVERITY[status] ?? 'neutral'}
    >
      {status.toLowerCase()}
      {decided && approver?.name ? ` by ${approver.name}` : ''}
    </Chip>
  )
}

// the validated arguments the tool would run with, from console's own record of the call
export function McpApprovalArguments({
  args,
  maxHeight,
}: {
  args: WorkbenchMcpApprovalFragment['arguments']
  maxHeight?: number
}) {
  if (!args || isEmpty(args)) return null
  return (
    <Code
      language="json"
      showHeader={false}
      css={{ maxHeight, overflow: 'auto' }}
    >
      {JSON.stringify(args, null, 2)}
    </Code>
  )
}

// what came of an approved call, which console runs itself: its output or error, and for async delivery whether it
// reached the devbox thread
export function McpApprovalOutcome({
  approval,
  maxHeight = 320,
}: {
  approval: Pick<
    WorkbenchMcpApprovalFragment,
    | 'status'
    | 'executedAt'
    | 'result'
    | 'error'
    | 'delivery'
    | 'deliveredAt'
    | 'deliveryError'
  >
  maxHeight?: number
}) {
  if (approval.status !== WorkbenchMcpApprovalStatus.Approved) return null
  if (!approval.executedAt)
    return <CaptionP $color="text-light">Running…</CaptionP>
  return (
    <Flex
      direction="column"
      gap="xsmall"
    >
      {approval.error ? (
        <Callout
          severity="danger"
          title="The approved call failed"
        >
          <span css={{ whiteSpace: 'pre-wrap', wordBreak: 'break-word' }}>
            {approval.error}
          </span>
        </Callout>
      ) : approval.result ? (
        <Code
          showHeader={false}
          css={{ maxHeight, overflow: 'auto' }}
        >
          {approval.result}
        </Code>
      ) : (
        <CaptionP $color="text-xlight">The call returned no output</CaptionP>
      )}
      {approval.delivery === WorkbenchMcpApprovalDelivery.Async &&
        !approval.deliveredAt &&
        approval.deliveryError && (
          <CaptionP $color="text-warning-light">
            Couldn't send the outcome to the devbox session:{' '}
            {approval.deliveryError}
          </CaptionP>
        )}
      {approval.delivery === WorkbenchMcpApprovalDelivery.Async &&
        approval.deliveredAt && (
          <CaptionP $color="text-xlight">
            The outcome was sent to the devbox session
          </CaptionP>
        )}
    </Flex>
  )
}
