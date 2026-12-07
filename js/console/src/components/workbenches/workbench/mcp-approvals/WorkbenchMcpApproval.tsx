import { Button, Card, Flex, useSetBreadcrumbs } from '@pluralsh/design-system'
import { WorkbenchEmptyState } from 'components/workbenches/common/WorkbenchEmptyState'
import { GqlError } from 'components/utils/Alert'
import { StackedText } from 'components/utils/table/StackedText'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { InlineLink } from 'components/utils/typography/InlineLink'
import { Body2BoldP, Body2P, CaptionP } from 'components/utils/typography/Text'
import {
  useApproveWorkbenchMcpApprovalMutation,
  useDenyWorkbenchMcpApprovalMutation,
  useWorkbenchMcpApprovalQuery,
  WorkbenchMcpApprovalFragment,
} from 'generated/graphql'
import { ReactNode, useMemo } from 'react'
import { Link, useOutletContext, useParams } from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchMcpApprovalAbsPath,
  WORKBENCH_MCP_APPROVAL_PARAM_ID,
} from 'routes/workbenchesRoutesConsts'
import { useTheme } from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import { getWorkbenchBreadcrumbs, WorkbenchOutletContext } from '../Workbench'
import {
  isMcpApprovalPending,
  McpApprovalArguments,
  McpApprovalOutcome,
  McpApprovalStatusChip,
  useMcpApprovalPolling,
} from './WorkbenchMcpApprovalDetails'

// an edit tool call made through the workbench MCP server, blocked until a user approves or denies it here
export function WorkbenchMcpApproval() {
  const { workbenchId, workbench } = useOutletContext<WorkbenchOutletContext>()
  const approvalId = useParams()[WORKBENCH_MCP_APPROVAL_PARAM_ID] ?? ''

  const { data, loading, error, startPolling, stopPolling } =
    useWorkbenchMcpApprovalQuery({
      variables: { id: approvalId },
      skip: !approvalId,
      fetchPolicy: 'cache-and-network',
    })
  const approval = data?.workbenchMcpApproval
  useMcpApprovalPolling(approval, startPolling, stopPolling)

  useSetBreadcrumbs(
    useMemo(
      () => [
        ...getWorkbenchBreadcrumbs(workbench),
        {
          label: approval?.tool ?? 'mcp approval',
          url: getWorkbenchMcpApprovalAbsPath({ workbenchId, approvalId }),
        },
      ],
      [approval?.tool, approvalId, workbench, workbenchId]
    )
  )

  return (
    <Flex
      direction="column"
      height="100%"
      width="100%"
      overflow="auto"
      padding="large"
    >
      <Flex
        direction="column"
        gap="large"
        width="100%"
        css={{ maxWidth: 750, marginInline: 'auto' }}
      >
        {error && !approval ? (
          <GqlError error={error} />
        ) : !approval ? (
          loading ? (
            <LoadingIndicator />
          ) : (
            <WorkbenchEmptyState
              inset={false}
              message="Approval not found"
              description="It may have been deleted, or you may not have access to it."
            />
          )
        ) : (
          <McpApprovalDetails
            workbenchId={workbenchId}
            approval={approval}
          />
        )}
      </Flex>
    </Flex>
  )
}

function McpApprovalDetails({
  workbenchId,
  approval,
}: {
  workbenchId: string
  approval: WorkbenchMcpApprovalFragment
}) {
  const theme = useTheme()
  const pending = isMcpApprovalPending(approval)
  const variables = { id: approval.id }
  const [approve, { loading: approving, error: approveError }] =
    useApproveWorkbenchMcpApprovalMutation({ variables })
  const [deny, { loading: denying, error: denyError }] =
    useDenyWorkbenchMcpApprovalMutation({ variables })
  const mutationError = approveError ?? denyError
  const instance = approval.instance

  return (
    <>
      <Flex
        justify="space-between"
        align="center"
        gap="medium"
      >
        <StackedText
          first={approval.tool}
          firstPartialType="subtitle2"
          firstColor="text"
          second={
            pending
              ? 'An agent wants to run this tool through the workbench MCP server. Plural runs it once you approve.'
              : 'An agent asked to run this tool through the workbench MCP server'
          }
          secondPartialType="body2"
          secondColor="text-xlight"
          gap="xxsmall"
        />
        <McpApprovalStatusChip
          approval={approval}
          size="medium"
        />
      </Flex>
      {mutationError && <GqlError error={mutationError} />}
      <Card
        css={{
          display: 'flex',
          flexDirection: 'column',
          gap: theme.spacing.medium,
          padding: theme.spacing.large,
        }}
      >
        <Field label="Requested by">
          {approval.user?.name ?? approval.user?.email ?? 'Unknown user'}
        </Field>
        {instance && (
          <Field label={approval.thread ? 'Devbox thread' : 'Devbox'}>
            <InlineLink
              as={Link}
              to={getWorkbenchDevboxInstanceAbsPath({
                workbenchId,
                instanceId: instance.id,
                threadId: approval.thread?.id,
              })}
            >
              {approval.thread?.title || instance.name || instance.id}
            </InlineLink>
          </Field>
        )}
        {approval.insertedAt && (
          <Field label="Requested">{formatDateTime(approval.insertedAt)}</Field>
        )}
        {pending && approval.expiresAt && (
          <Field label="Expires">
            {fromNow(approval.expiresAt)} ({formatDateTime(approval.expiresAt)})
          </Field>
        )}
        {!pending && approval.decidedAt && (
          <Field label="Decided">{formatDateTime(approval.decidedAt)}</Field>
        )}
        {approval.approver && (
          <Field label={pending ? 'Approver' : 'Decided by'}>
            {approval.approver.name ?? approval.approver.email}
          </Field>
        )}
        {approval.explanation && (
          <Field label="Explanation">{approval.explanation}</Field>
        )}
        <Flex
          direction="column"
          gap="xsmall"
        >
          <Body2BoldP>Arguments</Body2BoldP>
          {approval.arguments && Object.keys(approval.arguments).length ? (
            <McpApprovalArguments args={approval.arguments} />
          ) : (
            <CaptionP $color="text-xlight">No arguments</CaptionP>
          )}
        </Flex>
      </Card>
      {!pending && (
        <McpApprovalOutcome
          approval={approval}
          maxHeight={480}
        />
      )}
      {pending && (
        <Flex
          gap="medium"
          justify="flex-end"
        >
          <Button
            secondary
            destructive
            loading={denying}
            disabled={approving}
            onClick={() => deny()}
          >
            Deny
          </Button>
          <Button
            loading={approving}
            disabled={denying}
            onClick={() => approve()}
          >
            Approve
          </Button>
        </Flex>
      )}
    </>
  )
}

function Field({ label, children }: { label: string; children: ReactNode }) {
  return (
    <Flex
      direction="column"
      gap="xxsmall"
    >
      <Body2BoldP>{label}</Body2BoldP>
      <Body2P
        $color="text-light"
        css={{ whiteSpace: 'pre-wrap', wordBreak: 'break-word' }}
      >
        {children}
      </Body2P>
    </Flex>
  )
}
