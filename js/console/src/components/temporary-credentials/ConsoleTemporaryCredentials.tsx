import { Flex, useSetBreadcrumbs } from '@pluralsh/design-system'
import { PROFILE_BREADCRUMBS } from 'components/profile/MyProfile'
import { ProfileCard } from 'components/profile/Profile'
import { GqlError } from 'components/utils/Alert'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { CaptionP } from 'components/utils/typography/Text'
import {
  useTemporaryCredentialRequestsQuery,
  useTemporaryCredentialsQuery,
} from 'generated/graphql'
import { useMemo } from 'react'
import { mapExistingNodes } from 'utils/graphql'

import {
  CredentialCard,
  RequestCard,
  Section,
} from './ClusterTemporaryCredentials'
import { targetsConsole, targetsKubernetes } from './temporaryCredentialUtils'

const BREADCRUMBS = [...PROFILE_BREADCRUMBS, { label: 'temporary credentials' }]

export function ProfileTemporaryCredentials() {
  useSetBreadcrumbs(BREADCRUMBS)

  return (
    <ProfileCard>
      <ConsoleTemporaryCredentials />
    </ProfileCard>
  )
}

// requesting and activating temporary credentials that elevate console permissions. They aren't tied to a
// cluster, unlike kubernetes ones, which are requested from a cluster's dashboard
export function ConsoleTemporaryCredentials() {
  const {
    data: credentialsData,
    error: credentialsError,
    loading: credentialsLoading,
  } = useTemporaryCredentialsQuery({
    variables: { requestable: true },
    fetchPolicy: 'cache-and-network',
  })

  const {
    data: requestsData,
    error: requestsError,
    loading: requestsLoading,
    refetch: refetchRequests,
  } = useTemporaryCredentialRequestsQuery({
    variables: { live: true },
    fetchPolicy: 'cache-and-network',
    pollInterval: 10_000,
  })

  const credentials = useMemo(
    () =>
      mapExistingNodes(credentialsData?.temporaryCredentials).filter(
        targetsConsole
      ),
    [credentialsData?.temporaryCredentials]
  )
  const requests = useMemo(
    () =>
      mapExistingNodes(requestsData?.temporaryCredentialRequests).filter((r) =>
        targetsConsole(r.credential)
      ),
    [requestsData?.temporaryCredentialRequests]
  )

  return (
    <Flex
      direction="column"
      gap="large"
    >
      <Section title="Your console requests">
        {requestsError && (
          <GqlError
            header="Cannot load your requests"
            error={requestsError}
          />
        )}
        {!requestsData && requestsLoading ? (
          <LoadingIndicator />
        ) : requests.length === 0 ? (
          <CaptionP $color="text-xlight">No live requests.</CaptionP>
        ) : (
          requests.map((request) => (
            <RequestCard
              key={request.id}
              request={request}
              onChanged={() => refetchRequests()}
            />
          ))
        )}
      </Section>
      <Section title="Console credentials you can request">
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
            There are no console credentials you can request.
          </CaptionP>
        ) : (
          credentials.map((credential) => (
            <CredentialCard
              key={credential.id}
              credential={credential}
              disabledReason={
                targetsKubernetes(credential)
                  ? "Also grants Kubernetes access, so request it from a cluster's Kubernetes dashboard"
                  : undefined
              }
              onRequested={() => refetchRequests()}
            />
          ))
        )}
      </Section>
    </Flex>
  )
}
