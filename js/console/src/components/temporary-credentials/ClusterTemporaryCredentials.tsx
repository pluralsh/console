import {
  Button,
  Callout,
  Card,
  Checkbox,
  Chip,
  Codeline,
  Flex,
  Flyover,
  Input,
  KeyIcon,
  Tooltip,
} from '@pluralsh/design-system'
import { useSudoMutation } from 'components/sudo/useSudoMutation'
import { GqlError } from 'components/utils/Alert'
import { Confirm } from 'components/utils/Confirm'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import {
  Body2BoldP,
  Body2P,
  CaptionP,
  Subtitle2H1,
} from 'components/utils/typography/Text'
import {
  TemporaryCredentialFragment,
  TemporaryCredentialRequestFragment,
  TemporaryCredentialRequestStatus,
  useCancelTemporaryCredentialRequestMutation,
  useCreateTemporaryCredentialRequestMutation,
  useTemporaryCredentialRequestsQuery,
  useTemporaryCredentialsQuery,
} from 'generated/graphql'
import { FetchTemporaryCredentialDocument } from 'generated/graphql-documents'
import {
  clearTemporaryClusterCredential,
  setTemporaryClusterCredential,
} from 'helpers/temporaryCredentialStore'
import { isEmpty } from 'lodash'
import { ReactNode, useMemo, useState } from 'react'
import { getTemporaryCredentialApprovalLink } from 'routes/temporaryCredentialsRoutesConsts'
import { mapExistingNodes } from 'utils/graphql'

import {
  approvalCounts,
  formatCountdown,
  formatDeadline,
  formatTargets,
  RequestStatusChip,
  requestDeadline,
  targetsConsole,
  targetsKubernetes,
  useNow,
  useRefetchPermissions,
  useTemporaryClusterCredentials,
} from './temporaryCredentialUtils'

export type ClusterInfo = {
  id: string
  name: string
  handle?: Nullable<string>
}

type FetchedToken = {
  requestId: string
  token: string
  expiresAt: string
  groupName: string
}

// whether the current user can request at least one temporary credential for
// this cluster, false while loading or on error
export function useHasRequestableTemporaryCredentials(
  clusterId: Nullable<string>
) {
  const { data } = useTemporaryCredentialsQuery({
    variables: { clusterId, requestable: true, first: 1 },
    skip: !clusterId,
    fetchPolicy: 'cache-and-network',
  })
  // an approved request stays fetchable even if you can no longer make new ones
  const { data: approved } = useTemporaryCredentialRequestsQuery({
    variables: {
      clusterId,
      status: TemporaryCredentialRequestStatus.Approved,
      live: true,
      first: 1,
    },
    skip: !clusterId,
    fetchPolicy: 'cache-and-network',
  })

  return (
    !!clusterId &&
    (!isEmpty(mapExistingNodes(data?.temporaryCredentials)) ||
      !isEmpty(mapExistingNodes(approved?.temporaryCredentialRequests)))
  )
}

export function ClusterTemporaryCredentialsButton({
  cluster,
}: {
  cluster: Nullable<ClusterInfo>
}) {
  const [open, setOpen] = useState(false)
  const inUse = useTemporaryClusterCredentials().some(
    (c) => c.clusterId === cluster?.id
  )

  if (!cluster) return null

  // sits in a narrow sidebar footer, so the in use chip goes above the button
  return (
    <>
      {inUse && (
        <Chip
          size="small"
          severity="warning"
          css={{ alignSelf: 'flex-start' }}
        >
          Temporary credential in use
        </Chip>
      )}
      <Button
        small
        secondary
        startIcon={<KeyIcon />}
        onClick={() => setOpen(true)}
      >
        Temporary credentials
      </Button>
      <Flyover
        open={open}
        onClose={() => setOpen(false)}
        header={`Temporary credentials · ${cluster.name}`}
        width="min(640px, 100%)"
        minWidth={360}
      >
        {open && <ClusterTemporaryCredentials cluster={cluster} />}
      </Flyover>
    </>
  )
}

function ClusterTemporaryCredentials({ cluster }: { cluster: ClusterInfo }) {
  // a fetched token is only shown while this panel stays open, the server never returns it again
  const [fetched, setFetched] = useState<FetchedToken>()

  const {
    data: credentialsData,
    error: credentialsError,
    loading: credentialsLoading,
  } = useTemporaryCredentialsQuery({
    variables: { clusterId: cluster.id, requestable: true },
    fetchPolicy: 'cache-and-network',
  })

  const {
    data: requestsData,
    error: requestsError,
    loading: requestsLoading,
    refetch: refetchRequests,
  } = useTemporaryCredentialRequestsQuery({
    // only what's still in play, history isn't useful here
    variables: { clusterId: cluster.id, live: true },
    fetchPolicy: 'cache-and-network',
    pollInterval: 10_000,
  })

  const credentials = useMemo(
    () => mapExistingNodes(credentialsData?.temporaryCredentials),
    [credentialsData?.temporaryCredentials]
  )
  const requests = useMemo(
    () => mapExistingNodes(requestsData?.temporaryCredentialRequests),
    [requestsData?.temporaryCredentialRequests]
  )

  return (
    <Flex
      direction="column"
      gap="large"
    >
      <Body2P $color="text-light">
        Temporary credentials grant elevated, time limited access to this
        cluster once enough approvers sign off. Request one, share the approval
        link, and fetch the credential once it's approved.
      </Body2P>
      {fetched && (
        <FetchedTokenPanel
          fetched={fetched}
          cluster={cluster}
          onDismiss={() => setFetched(undefined)}
        />
      )}
      <Section title="Your requests">
        {requestsError && (
          <GqlError
            header="Cannot load your requests"
            error={requestsError}
          />
        )}
        {!requestsData && requestsLoading ? (
          <LoadingIndicator />
        ) : requests.length === 0 ? (
          <CaptionP $color="text-xlight">
            You have no requests for this cluster.
          </CaptionP>
        ) : (
          requests.map((request) => (
            <RequestCard
              key={request.id}
              request={request}
              cluster={cluster}
              onFetched={(token) => {
                setFetched(token)
                refetchRequests()
              }}
              onChanged={() => refetchRequests()}
            />
          ))
        )}
      </Section>
      <Section title="Credentials you can request">
        {credentialsError && (
          <GqlError
            header="Cannot load temporary credentials"
            error={credentialsError}
          />
        )}
        {!credentialsData && credentialsLoading ? (
          <LoadingIndicator />
        ) : credentials.length === 0 ? (
          <CaptionP $color="text-xlight">
            There are no temporary credentials you can request for this cluster.
            Admins can set them up under Settings → Temporary credentials.
          </CaptionP>
        ) : (
          credentials.map((credential) => (
            <CredentialCard
              key={credential.id}
              credential={credential}
              clusterId={cluster.id}
              onRequested={() => refetchRequests()}
            />
          ))
        )}
      </Section>
    </Flex>
  )
}

export function Section({
  title,
  children,
}: {
  title: string
  children: ReactNode
}) {
  return (
    <Flex
      direction="column"
      gap="small"
    >
      <Subtitle2H1>{title}</Subtitle2H1>
      {children}
    </Flex>
  )
}

export function Detail({
  label,
  children,
}: {
  label: string
  children: ReactNode
}) {
  return (
    <Flex
      direction="column"
      gap="xxxsmall"
      minWidth={0}
    >
      <CaptionP $color="text-xlight">{label}</CaptionP>
      <Body2P css={{ overflowWrap: 'anywhere' }}>{children}</Body2P>
    </Flex>
  )
}

export function CredentialCard({
  credential,
  clusterId,
  disabledReason,
  onRequested,
}: {
  credential: TemporaryCredentialFragment
  // unset for console only credentials, whose requests have no cluster
  clusterId?: string
  disabledReason?: string
  onRequested: () => void
}) {
  const [requesting, setRequesting] = useState(false)
  const [reason, setReason] = useState('')
  const [mutation, { loading, error }] =
    useCreateTemporaryCredentialRequestMutation({
      onCompleted: () => {
        setRequesting(false)
        setReason('')
        onRequested()
      },
    })

  return (
    <Card
      fillLevel={2}
      css={{ padding: 16 }}
    >
      <Flex
        direction="column"
        gap="small"
      >
        <Flex
          justify="space-between"
          align="flex-start"
          gap="small"
        >
          <Flex
            direction="column"
            gap="xxxsmall"
          >
            <Body2BoldP>{credential.name}</Body2BoldP>
            {credential.description && (
              <CaptionP $color="text-light">{credential.description}</CaptionP>
            )}
          </Flex>
          {!requesting && (
            <Tooltip
              label={disabledReason}
              placement="top"
              displayOn={disabledReason ? undefined : 'none'}
            >
              {/* disabled buttons don't fire pointer events, the tooltip hangs off the wrapper */}
              <span>
                <Button
                  small
                  disabled={!!disabledReason}
                  onClick={() => setRequesting(true)}
                >
                  Request
                </Button>
              </span>
            </Tooltip>
          )}
        </Flex>
        <Flex
          gap="large"
          wrap="wrap"
        >
          <Detail label="Group">{credential.groupName}</Detail>
          <Detail label="Grants">{formatTargets(credential)}</Detail>
          <Detail label="Duration">{credential.duration}</Detail>
          <Detail label="Approvals needed">
            {credential.approvalsRequired}
          </Detail>
        </Flex>
        {requesting && (
          <Flex
            direction="column"
            gap="small"
          >
            {error && (
              <GqlError
                header="Cannot request this credential"
                error={error}
              />
            )}
            <Input
              placeholder="Why do you need it? (optional, shown to approvers)"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
            <Flex
              gap="small"
              justify="flex-end"
            >
              <Button
                small
                secondary
                onClick={() => setRequesting(false)}
              >
                Cancel
              </Button>
              <Button
                small
                loading={loading}
                onClick={() =>
                  mutation({
                    variables: {
                      attributes: {
                        credentialId: credential.id,
                        clusterId,
                        reason: reason.trim() || undefined,
                      },
                    },
                  }).catch(() => {})
                }
              >
                Submit request
              </Button>
            </Flex>
          </Flex>
        )}
      </Flex>
    </Card>
  )
}

export function RequestCard({
  request,
  cluster,
  onFetched,
  onChanged,
}: {
  request: TemporaryCredentialRequestFragment
  // the cluster dashboard this is shown in, unset outside of one
  cluster?: ClusterInfo
  onFetched?: (token: FetchedToken) => void
  onChanged?: () => void
}) {
  const { approved } = approvalCounts(request)
  const deadline = requestDeadline(request)
  const pending =
    request.status === TemporaryCredentialRequestStatus.Pending &&
    !request.expired
  const approvedAndFetchable =
    request.status === TemporaryCredentialRequestStatus.Approved &&
    !request.expired
  const elevating =
    request.status === TemporaryCredentialRequestStatus.Fulfilled &&
    !request.expired &&
    targetsConsole(request.credential)
  const inUse = useTemporaryClusterCredentials().find(
    (c) => c.requestId === request.id
  )

  return (
    <Card
      fillLevel={2}
      css={{ padding: 16 }}
    >
      <Flex
        direction="column"
        gap="small"
      >
        <Flex
          justify="space-between"
          align="center"
          gap="small"
        >
          <Body2BoldP>
            {request.credential?.name ?? request.groupName}
          </Body2BoldP>
          <Flex gap="xsmall">
            {inUse && (
              <Chip
                size="small"
                severity="warning"
              >
                In use in dashboard
              </Chip>
            )}
            <RequestStatusChip request={request} />
          </Flex>
        </Flex>
        <Flex
          gap="large"
          wrap="wrap"
        >
          <Detail label="Group">{request.groupName}</Detail>
          <Detail label="Duration">{request.duration}</Detail>
          <Detail label="Approvals">
            {approved} / {request.approvalsRequired}
          </Detail>
          {deadline && (
            <Detail label={deadline.label}>
              {formatDeadline(deadline.at)}
            </Detail>
          )}
        </Flex>
        {request.reason && <Detail label="Reason">{request.reason}</Detail>}
        {pending && <PendingActions request={request} />}
        {approvedAndFetchable &&
          (cluster ? (
            <FetchCredential
              request={request}
              cluster={cluster}
              onFetched={(token) => onFetched?.(token)}
            />
          ) : targetsKubernetes(request.credential) ? (
            <CaptionP $color="text-light">
              Fetch it from the Kubernetes dashboard of{' '}
              {request.cluster?.name ?? 'its cluster'}.
            </CaptionP>
          ) : (
            <ActivateElevation
              request={request}
              onActivated={onChanged}
            />
          ))}
        {elevating && (
          <EndElevation
            request={request}
            onEnded={onChanged}
          />
        )}
        {inUse && (
          <Flex justify="flex-end">
            <Button
              small
              secondary
              onClick={() => clearTemporaryClusterCredential(inUse.clusterId)}
            >
              Stop using in dashboard
            </Button>
          </Flex>
        )}
      </Flex>
    </Card>
  )
}

function PendingActions({
  request,
}: {
  request: TemporaryCredentialRequestFragment
}) {
  const [mutation, { loading, error }] =
    useCancelTemporaryCredentialRequestMutation({
      variables: { id: request.id },
    })

  return (
    <Flex
      direction="column"
      gap="small"
    >
      <CaptionP $color="text-light">Share this link with an approver:</CaptionP>
      <Codeline>
        {getTemporaryCredentialApprovalLink(request.externalId)}
      </Codeline>
      {error && (
        <GqlError
          header="Cannot cancel this request"
          error={error}
        />
      )}
      <Flex justify="flex-end">
        <Button
          small
          secondary
          destructive
          loading={loading}
          onClick={() => mutation().catch(() => {})}
        >
          Cancel request
        </Button>
      </Flex>
    </Flex>
  )
}

function FetchCredential({
  request,
  cluster,
  onFetched,
}: {
  request: TemporaryCredentialRequestFragment
  cluster: ClusterInfo
  onFetched: (token: FetchedToken) => void
}) {
  const [useInDashboard, setUseInDashboard] = useState(false)
  const refetchPermissions = useRefetchPermissions()
  const [mutation, { loading, error }] = useSudoMutation(
    FetchTemporaryCredentialDocument
  )

  const fetch = async () => {
    const result = await mutation({ variables: { id: request.id } })
    const fetched = result?.data?.fetchTemporaryCredential

    if (!fetched) return
    if (targetsConsole(request.credential)) refetchPermissions()
    if (!fetched.token) return

    if (useInDashboard)
      setTemporaryClusterCredential({
        clusterId: cluster.id,
        clusterName: cluster.name,
        token: fetched.token,
        expiresAt: fetched.expiresAt,
        requestId: request.id,
        groupName: fetched.request.groupName,
      })

    onFetched({
      requestId: request.id,
      token: fetched.token,
      expiresAt: fetched.expiresAt,
      groupName: fetched.request.groupName,
    })
  }

  return (
    <Flex
      direction="column"
      gap="small"
    >
      {error && (
        <GqlError
          header="Cannot fetch this credential"
          error={error}
        />
      )}
      <Checkbox
        small
        checked={useInDashboard}
        onChange={(e) => setUseInDashboard(e.target.checked)}
      >
        Use this credential in the dashboard for this cluster
      </Checkbox>
      <CaptionP $color="text-xlight">
        The credential can only be fetched once, and you'll be asked to log in
        again first.
        {targetsConsole(request.credential) &&
          ' Fetching also elevates your console permissions until it expires.'}
      </CaptionP>
      <Flex justify="flex-end">
        <Button
          small
          loading={loading}
          onClick={fetch}
        >
          Fetch credential
        </Button>
      </Flex>
    </Flex>
  )
}

function FetchedTokenPanel({
  fetched,
  cluster,
  onDismiss,
}: {
  fetched: FetchedToken
  cluster: ClusterInfo
  onDismiss: () => void
}) {
  const now = useNow()
  const remaining = new Date(fetched.expiresAt).getTime() - now
  const handle = cluster.handle ?? cluster.name

  return (
    <Callout
      severity="warning"
      title="Copy your credential now"
    >
      <Flex
        direction="column"
        gap="small"
      >
        <Body2P>
          This is the only time this credential is shown, it can't be fetched or
          shown again. It expires{' '}
          {remaining > 0
            ? `in ${formatCountdown(remaining)} (${formatDeadline(fetched.expiresAt)})`
            : 'now'}
          .
        </Body2P>
        <Codeline displayText="•••••••• (click copy to copy the token)">
          {fetched.token}
        </Codeline>
        <Body2P>
          To use it with kubectl, generate a kubeconfig with the Plural CLI. It
          reads the token from stdin, e.g. straight from your clipboard:
        </Body2P>
        <Codeline>{`pbpaste | plural cd clusters kubeconfig @${handle} --temp -`}</Codeline>
        <CaptionP $color="text-light">
          On Linux use <code>xclip -o -selection clipboard</code> or{' '}
          <code>wl-paste</code> in place of <code>pbpaste</code>.
        </CaptionP>
        <Flex justify="flex-end">
          <Button
            small
            secondary
            onClick={onDismiss}
          >
            I've copied it
          </Button>
        </Flex>
      </Flex>
    </Callout>
  )
}

// activates an approved console only request: your console sessions carry its group until it expires
function ActivateElevation({
  request,
  onActivated,
}: {
  request: TemporaryCredentialRequestFragment
  onActivated?: () => void
}) {
  const refetchPermissions = useRefetchPermissions()
  const [mutation, { loading, error }] = useSudoMutation(
    FetchTemporaryCredentialDocument
  )

  const activate = async () => {
    const result = await mutation({ variables: { id: request.id } })

    if (!result?.data?.fetchTemporaryCredential) return
    onActivated?.()
    refetchPermissions()
  }

  return (
    <Flex
      direction="column"
      gap="small"
    >
      {error && (
        <GqlError
          header="Cannot activate this credential"
          error={error}
        />
      )}
      <Flex
        justify="flex-end"
        align="center"
        gap="small"
      >
        <CaptionP $color="text-xlight">
          You'll be asked to log in again.
        </CaptionP>
        <Tooltip
          placement="top"
          label={`Adds ${request.groupName} to your console permissions for ${request.duration}. They can take up to 30s to apply.`}
        >
          <Button
            small
            loading={loading}
            onClick={activate}
          >
            Activate
          </Button>
        </Tooltip>
      </Flex>
    </Flex>
  )
}

// ends a live console elevation early, a fetched kubernetes token stays valid until it expires
export function EndElevation({
  request,
  onEnded,
}: {
  request: TemporaryCredentialRequestFragment
  onEnded?: () => void
}) {
  const [confirming, setConfirming] = useState(false)

  return (
    <Flex justify="flex-end">
      <Button
        small
        secondary
        destructive
        onClick={() => setConfirming(true)}
      >
        End elevation
      </Button>
      <EndElevationConfirm
        request={request}
        open={confirming}
        onClose={() => setConfirming(false)}
        onEnded={onEnded}
      />
    </Flex>
  )
}

export function EndElevationConfirm({
  request,
  open,
  onClose,
  onEnded,
}: {
  request: TemporaryCredentialRequestFragment
  open: boolean
  onClose: () => void
  onEnded?: () => void
}) {
  const refetchPermissions = useRefetchPermissions()
  const [mutation, { loading, error }] =
    useCancelTemporaryCredentialRequestMutation({
      variables: { id: request.id },
      onCompleted: () => {
        onClose()
        onEnded?.()
        refetchPermissions()
      },
    })

  return (
    <Confirm
      open={open}
      close={onClose}
      destructive
      label="End elevation"
      loading={loading}
      error={error}
      submit={() => mutation().catch(() => {})}
      title="End elevation"
      text={
        <>
          Drop <Body2BoldP as="span">{request.groupName}</Body2BoldP> from your
          console permissions now? You'd need a new request to get it back.
          {targetsKubernetes(request.credential) &&
            ' A fetched Kubernetes credential stays valid until it expires.'}
        </>
      }
    />
  )
}
