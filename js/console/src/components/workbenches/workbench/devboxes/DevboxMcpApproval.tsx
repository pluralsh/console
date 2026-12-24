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

// an approval's outcome that console had to deliver to the thread as a prompt, because the call that asked for it
// was gone by then (Approvals.outcome_prompt_id): the approval's card already shows it, so it's left out of the
// thread's history and queue
export const MCP_OUTCOME_PROMPT_PREFIX = 'mcp-approval:'
export const isMcpOutcomePrompt = (promptId: Nullable<string>) =>
  !!promptId?.startsWith(MCP_OUTCOME_PROMPT_PREFIX)

// a workbench MCP edit tool call's approval: console's own interaction, raised on the thread by the workbench MCP
// server rather than by the box
export const mcpApprovalId = (interaction: DevboxInteractionFragment) =>
  interaction.kind === DevboxInteractionKind.McpApproval
    ? (interaction.mcpApprovalId ?? null)
    : null

// Shows what's being approved from console's record of the call, and answers it: console decides the approval from
// the answer (Threads.respond), approving only an accepted {approve: true}, then runs the call itself and shows its
// outcome here
export function DevboxMcpApproval({
  approvalId,
  title,
  answerable,
  onRespond,
  loading,
}: {
  approvalId: string
  // the card's own title, eg "Approve exec_k8s_pod": the approval shows the one header, with its status
  title: string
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
      <Flex
        justify="space-between"
        align="center"
        gap="small"
      >
        <Body2BoldP>{pending ? title : (approval?.tool ?? title)}</Body2BoldP>
        {approval && !pending && <McpApprovalStatusChip approval={approval} />}
      </Flex>
      {error && !approval && <GqlError error={error} />}
      {approval && (
        <>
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
