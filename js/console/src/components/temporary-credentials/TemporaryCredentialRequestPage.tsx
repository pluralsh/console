import {
  Button,
  Card,
  EmptyState,
  Flex,
  Tooltip,
  useSetBreadcrumbs,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { useSudoMutation } from 'components/sudo/useSudoMutation'
import { GqlError } from 'components/utils/Alert'
import { ScrollablePage } from 'components/utils/layout/ScrollablePage'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import {
  Body2BoldP,
  Body2P,
  CaptionP,
  Title1H1,
} from 'components/utils/typography/Text'
import {
  TemporaryCredentialDecision,
  TemporaryCredentialRequestFragment,
  TemporaryCredentialRequestStatus,
  useTemporaryCredentialRequestQuery,
} from 'generated/graphql'
import {
  ApproveTemporaryCredentialRequestDocument,
  DenyTemporaryCredentialRequestDocument,
} from 'generated/graphql-documents'
import { isEmpty } from 'lodash'
import { ReactNode } from 'react'
import { useParams } from 'react-router-dom'
import { TEMPORARY_CREDENTIAL_REQUEST_PARAM_ID } from 'routes/temporaryCredentialsRoutesConsts'
import { useTheme } from 'styled-components'

import {
  approvalCounts,
  formatCredentialTags,
  formatDeadline,
  formatTargets,
  RequestStatusChip,
  requestDeadline,
  targetsKubernetes,
} from './temporaryCredentialUtils'

const BREADCRUMBS = [{ label: 'temporary credential request' }]

export function TemporaryCredentialRequestPage() {
  const externalId = useParams()[TEMPORARY_CREDENTIAL_REQUEST_PARAM_ID]
  const theme = useTheme()
  useSetBreadcrumbs(BREADCRUMBS)

  const { data, loading, error, refetch } = useTemporaryCredentialRequestQuery({
    variables: { externalId },
    skip: !externalId,
    fetchPolicy: 'cache-and-network',
    errorPolicy: 'all',
  })
  const request = data?.temporaryCredentialRequest

  let content: ReactNode
  if (request)
    content = (
      <RequestDetails
        request={request}
        refetch={refetch}
      />
    )
  else if (loading) content = <LoadingIndicator />
  else if (error && !isNotFound(error))
    content = (
      <GqlError
        header="Cannot load this request"
        error={error}
      />
    )
  else
    content = (
      <EmptyState
        message="Request not found"
        description="This temporary credential request doesn't exist, or you're neither its requester nor one of its approvers. Check the link you were sent."
      />
    )

  return (
    <ScrollablePage>
      <div
        css={{
          display: 'flex',
          flexDirection: 'column',
          gap: theme.spacing.large,
          width: '100%',
          maxWidth: 720,
          margin: '0 auto',
          padding: `${theme.spacing.xlarge}px 0`,
        }}
      >
        <Title1H1>Temporary credential request</Title1H1>
        {content}
      </div>
    </ScrollablePage>
  )
}

function isNotFound(error: { message?: string }) {
  return /not found|forbidden|not allowed|permission/i.test(error.message ?? '')
}

function RequestDetails({
  request,
  refetch,
}: {
  request: TemporaryCredentialRequestFragment
  refetch: () => unknown
}) {
  const theme = useTheme()
  const { me } = useLogin()
  const { approved, denied } = approvalCounts(request)
  const deadline = requestDeadline(request)
  // console only requests have no cluster
  const kubernetes = !!request.cluster || targetsKubernetes(request.credential)
  const disabledReason = request.canRespond
    ? null
    : cannotRespondReason(
        request,
        !!me?.id && request.user?.id === me.id,
        me?.id
      )

  return (
    <Card css={{ padding: theme.spacing.large }}>
      <Flex
        direction="column"
        gap="large"
      >
        <Flex
          justify="space-between"
          align="center"
        >
          <Body2BoldP>
            {request.credential?.name ?? request.groupName}
          </Body2BoldP>
          <RequestStatusChip request={request} />
        </Flex>
        {request.credential?.description && (
          <Body2P $color="text-light">{request.credential.description}</Body2P>
        )}
        <DetailGrid>
          <Detail label="Requested by">
            {request.user?.name ?? 'Unknown user'}
            {request.user?.email && (
              <CaptionP $color="text-light">{request.user.email}</CaptionP>
            )}
          </Detail>
          <Detail label="Grants">
            {request.credential ? formatTargets(request.credential) : '-'}
          </Detail>
          {kubernetes && (
            <Detail label="Cluster">
              {request.cluster?.name ?? '-'}
              {request.cluster?.handle && (
                <CaptionP $color="text-light">
                  @{request.cluster.handle}
                </CaptionP>
              )}
            </Detail>
          )}
          {kubernetes && request.credential?.project && (
            <Detail label="Credential project">
              {request.credential.project.name}
            </Detail>
          )}
          {kubernetes && !isEmpty(request.credential?.tags) && (
            <Detail label="Credential cluster tags">
              {formatCredentialTags(request.credential?.tags)}
            </Detail>
          )}
          <Detail label="Group granted">{request.groupName}</Detail>
          <Detail label="Duration">{request.duration}</Detail>
          <Detail label="Approvals">
            {approved} of {request.approvalsRequired} required
            {denied > 0 && ` · ${denied} denied`}
          </Detail>
          {deadline && (
            <Detail label={deadline.label}>
              {formatDeadline(deadline.at)}
              {request.expired && ' (lapsed)'}
            </Detail>
          )}
        </DetailGrid>
        <Detail label="Reason">
          {request.reason || (
            <CaptionP $color="text-xlight">No reason given</CaptionP>
          )}
        </Detail>
        {(request.approvals?.length ?? 0) > 0 && (
          <Detail label="Responses">
            <Flex
              direction="column"
              gap="xxsmall"
            >
              {request.approvals?.map(
                (approval) =>
                  approval && (
                    <Body2P key={approval.id}>
                      {approval.decision === TemporaryCredentialDecision.Approve
                        ? 'Approved'
                        : 'Denied'}{' '}
                      by {approval.user?.name ?? 'unknown user'}
                      {approval.user?.email && ` (${approval.user.email})`}
                    </Body2P>
                  )
              )}
            </Flex>
          </Detail>
        )}
        <RespondActions
          request={request}
          refetch={refetch}
          disabledReason={disabledReason}
        />
      </Flex>
    </Card>
  )
}

function cannotRespondReason(
  request: TemporaryCredentialRequestFragment,
  isOwn: boolean,
  myId: Nullable<string>
) {
  if (request.status !== TemporaryCredentialRequestStatus.Pending)
    return `This request was already ${request.status.toLowerCase()}`
  if (request.expired) return 'This request has lapsed'
  if (request.approvals?.some((a) => !!myId && a?.user?.id === myId))
    return "You've already responded to this request"
  if (isOwn) return "You can't approve your own request"

  return "You aren't an approver of this credential"
}

function RespondActions({
  request,
  refetch,
  disabledReason,
}: {
  request: TemporaryCredentialRequestFragment
  refetch: () => unknown
  disabledReason: Nullable<string>
}) {
  const [approve, { loading: approving, error: approveError }] =
    useSudoMutation(ApproveTemporaryCredentialRequestDocument, {
      variables: { id: request.id },
      onCompleted: () => refetch(),
    })
  const [deny, { loading: denying, error: denyError }] = useSudoMutation(
    DenyTemporaryCredentialRequestDocument,
    { variables: { id: request.id }, onCompleted: () => refetch() }
  )
  const error = approveError ?? denyError

  return (
    <Flex
      direction="column"
      gap="medium"
    >
      {error && (
        <GqlError
          header="Cannot respond to this request"
          error={error}
        />
      )}
      <Flex
        gap="medium"
        justify="flex-end"
      >
        <WithReason reason={disabledReason}>
          <Button
            destructive
            loading={denying}
            disabled={!!disabledReason || approving}
            onClick={() => deny()}
          >
            Deny
          </Button>
        </WithReason>
        <WithReason reason={disabledReason}>
          <Button
            loading={approving}
            disabled={!!disabledReason || denying}
            onClick={() => approve()}
          >
            Approve
          </Button>
        </WithReason>
      </Flex>
    </Flex>
  )
}

// disabled buttons don't fire pointer events, so the tooltip hangs off a wrapper
function WithReason({
  reason,
  children,
}: {
  reason: Nullable<string>
  children: ReactNode
}) {
  if (!reason) return children

  return (
    <Tooltip
      placement="top"
      label={reason}
    >
      <span>{children}</span>
    </Tooltip>
  )
}

function DetailGrid({ children }: { children: ReactNode }) {
  const theme = useTheme()

  return (
    <div
      css={{
        display: 'grid',
        gridTemplateColumns: 'repeat(auto-fill, minmax(200px, 1fr))',
        gap: theme.spacing.large,
      }}
    >
      {children}
    </div>
  )
}

function Detail({ label, children }: { label: string; children: ReactNode }) {
  return (
    <Flex
      direction="column"
      gap="xxsmall"
      minWidth={0}
    >
      <CaptionP $color="text-xlight">{label}</CaptionP>
      <Body2P
        as="div"
        css={{ overflowWrap: 'anywhere' }}
      >
        {children}
      </Body2P>
    </Flex>
  )
}
