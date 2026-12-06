import { Button, Flex, LinkoutIcon } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import {
  isMcpApprovalPending,
  useMcpApprovalPolling,
  McpApprovalArguments,
  McpApprovalOutcome,
  McpApprovalStatusChip,
} from 'components/workbenches/workbench/mcp-approvals/WorkbenchMcpApprovalDetails'
import {
  DevboxElicitationAction,
  DevboxInteractionFragment,
  DevboxInteractionKind,
  useWorkbenchMcpApprovalQuery,
} from 'generated/graphql'
import { Link } from 'react-router-dom'
import { getWorkbenchMcpApprovalAbsPath } from 'routes/workbenchesRoutesConsts'
import type { DevboxRespond } from './DevboxInteractionCard'

// a workbench MCP edit tool call's approval: console's own interaction, raised on the thread by the workbench MCP
// server rather than by the box
export const mcpApprovalId = (interaction: DevboxInteractionFragment) =>
  interaction.kind === DevboxInteractionKind.McpApproval
    ? (interaction.mcpApproval?.id ?? null)
    : null

// Shows what's being approved from console's record of the call, and answers it: console decides the approval from
// the answer (Threads.respond), approving only an accepted {approve: true}, then runs the call itself and shows its
// outcome here
export function DevboxMcpApproval({
  approvalId,
  answerable,
  onRespond,
  loading,
}: {
  approvalId: string
  answerable: boolean
  onRespond: DevboxRespond
  loading: boolean
}) {
  const { data, error, startPolling, stopPolling } =
    useWorkbenchMcpApprovalQuery({
      variables: { id: approvalId },
      fetchPolicy: 'cache-and-network',
    })
  const approval = data?.workbenchMcpApproval
  useMcpApprovalPolling(approval, startPolling, stopPolling)
  const pending = isMcpApprovalPending(approval)
  // denying is always safe, so it stays possible if the approval can't be read
  const unreadable = !!error && !approval

  return (
    <Flex
      direction="column"
      gap="small"
    >
      {error && !approval && <GqlError error={error} />}
      {approval && (
        <>
          <Flex
            justify="space-between"
            align="center"
            gap="small"
          >
            <Body2BoldP>{approval.tool}</Body2BoldP>
            {!pending && <McpApprovalStatusChip approval={approval} />}
          </Flex>
          {approval.explanation && (
            <CaptionP $color="text-light">{approval.explanation}</CaptionP>
          )}
          <McpApprovalArguments
            args={approval.arguments}
            maxHeight={240}
          />
          <McpApprovalOutcome
            approval={approval}
            maxHeight={240}
          />
        </>
      )}
      <Flex
        gap="small"
        wrap="wrap"
      >
        {answerable && pending && (
          <Button
            xsmall
            disabled={loading}
            onClick={() =>
              onRespond({
                action: DevboxElicitationAction.Accept,
                // the Json scalar only parses JSON-encoded strings
                content: JSON.stringify({ approve: true }),
              })
            }
          >
            Approve
          </Button>
        )}
        {answerable && (pending || unreadable) && (
          <Button
            xsmall
            secondary
            destructive
            disabled={loading}
            onClick={() =>
              onRespond({ action: DevboxElicitationAction.Decline })
            }
          >
            Deny
          </Button>
        )}
        {approval?.workbench?.id && (
          <Button
            xsmall
            tertiary
            as={Link}
            to={getWorkbenchMcpApprovalAbsPath({
              workbenchId: approval.workbench.id,
              approvalId,
            })}
            endIcon={<LinkoutIcon />}
          >
            Open in Plural
          </Button>
        )}
      </Flex>
    </Flex>
  )
}
