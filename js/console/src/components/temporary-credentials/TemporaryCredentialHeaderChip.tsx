import {
  Chip,
  CloseIcon,
  Flex,
  IconFrame,
  Tooltip,
} from '@pluralsh/design-system'
import {
  clearTemporaryClusterCredential,
  TemporaryClusterCredential,
} from 'helpers/temporaryCredentialStore'

import {
  formatCountdown,
  useNow,
  useTemporaryClusterCredentials,
} from './temporaryCredentialUtils'

// shown in the app header while the dashboard reads any cluster with a temporary credential
export function TemporaryCredentialHeaderChips() {
  return useTemporaryClusterCredentials().map((credential) => (
    <TemporaryCredentialHeaderChip
      key={credential.clusterId}
      credential={credential}
    />
  ))
}

function TemporaryCredentialHeaderChip({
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
      <Tooltip
        placement="bottom"
        label={
          <>
            The Kubernetes dashboard is using a temporary credential with
            elevated permissions (group {credential.groupName}) for {cluster},
            in place of your own identity. It stops when it expires or when you
            stop using it, and a reload also drops it.
          </>
        }
      >
        <Chip
          size="small"
          severity="warning"
          css={{ whiteSpace: 'nowrap' }}
        >
          Temporary credential · {cluster} · {credential.groupName} · expires in{' '}
          {formatCountdown(credential.expiresAt - now)}
        </Chip>
      </Tooltip>
      <IconFrame
        clickable
        size="small"
        icon={<CloseIcon />}
        tooltip="Stop using this temporary credential"
        onClick={() => clearTemporaryClusterCredential(credential.clusterId)}
      />
    </Flex>
  )
}
