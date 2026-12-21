import {
  Button,
  Card,
  EmptyState,
  Flex,
  ListBoxItem,
  PencilIcon,
  PlusIcon,
  Table,
  TrashCanIcon,
  useSetBreadcrumbs,
} from '@pluralsh/design-system'
import { createColumnHelper } from '@tanstack/react-table'
import { useLogin } from 'components/contexts'
import { PageToolbarPortal } from 'components/layout/PageToolbar'
import {
  approvalCounts,
  formatCredentialTags,
  formatDeadline,
  formatTargets,
  RequestStatusChip,
  targetsKubernetes,
} from 'components/temporary-credentials/temporaryCredentialUtils'
import { GqlError } from 'components/utils/Alert'
import { Confirm } from 'components/utils/Confirm'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { MoreMenu } from 'components/utils/MoreMenu'
import { StackedText } from 'components/utils/table/StackedText'
import {
  Body2BoldP,
  CaptionP,
  Subtitle2H1,
} from 'components/utils/typography/Text'
import {
  TemporaryCredentialFragment,
  TemporaryCredentialRequestStatus,
  useDeleteTemporaryCredentialMutation,
  useTemporaryCredentialRequestsQuery,
  useTemporaryCredentialsQuery,
} from 'generated/graphql'
import { useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { TEMPORARY_CREDENTIALS_SETTINGS_ABS_PATH } from 'routes/settingsRoutesConst'
import { getTemporaryCredentialRequestAbsPath } from 'routes/temporaryCredentialsRoutesConsts'
import { useTheme } from 'styled-components'
import { mapExistingNodes } from 'utils/graphql'

import { SETTINGS_BREADCRUMBS, SettingsDescription } from '../Settings'
import { TemporaryCredentialModal } from './TemporaryCredentialModal'

const BREADCRUMBS = [
  ...SETTINGS_BREADCRUMBS,
  {
    label: 'temporary credentials',
    url: TEMPORARY_CREDENTIALS_SETTINGS_ABS_PATH,
  },
]

export function TemporaryCredentialsSettings() {
  useSetBreadcrumbs(BREADCRUMBS)
  const { me } = useLogin()
  const isAdmin = !!me?.roles?.admin
  const [creating, setCreating] = useState(false)

  return (
    <Flex
      direction="column"
      gap="large"
      css={{ overflow: 'auto', paddingBottom: 24 }}
    >
      <SettingsDescription>
        Just in time credentials: users request one, approvers sign off, and the
        requester gets an otherwise empty group for a short while, in a
        Kubernetes token for a cluster, in their console permissions, or both.
      </SettingsDescription>
      {isAdmin && (
        <PageToolbarPortal>
          <Button
            small
            startIcon={<PlusIcon />}
            onClick={() => setCreating(true)}
          >
            Create temporary credential
          </Button>
        </PageToolbarPortal>
      )}
      <RequestsToApprove />
      <Flex
        direction="column"
        gap="small"
      >
        <Subtitle2H1>Credentials</Subtitle2H1>
        <CredentialsTable isAdmin={isAdmin} />
      </Flex>
      <TemporaryCredentialModal
        open={creating}
        onClose={() => setCreating(false)}
      />
    </Flex>
  )
}

function RequestsToApprove() {
  const theme = useTheme()
  const { data, loading, error } = useTemporaryCredentialRequestsQuery({
    variables: {
      approvable: true,
      status: TemporaryCredentialRequestStatus.Pending,
    },
    fetchPolicy: 'cache-and-network',
    pollInterval: 30_000,
  })
  const requests = useMemo(
    () =>
      mapExistingNodes(data?.temporaryCredentialRequests).filter(
        (r) => !r.expired
      ),
    [data?.temporaryCredentialRequests]
  )

  return (
    <Flex
      direction="column"
      gap="small"
    >
      <Subtitle2H1>Requests to approve</Subtitle2H1>
      {error && (
        <GqlError
          header="Cannot load requests to approve"
          error={error}
        />
      )}
      {!data && loading ? (
        <LoadingIndicator />
      ) : requests.length === 0 ? (
        <CaptionP $color="text-xlight">
          No requests are waiting for your approval.
        </CaptionP>
      ) : (
        requests.map((request) => {
          const { approved } = approvalCounts(request)
          const target = request.cluster
            ? `on ${request.cluster.name}`
            : targetsKubernetes(request.credential)
              ? 'on a cluster'
              : 'for the console'

          return (
            <Link
              key={request.id}
              to={getTemporaryCredentialRequestAbsPath(request.externalId)}
              css={{ textDecoration: 'none', color: 'inherit' }}
            >
              <Card
                clickable
                css={{ padding: theme.spacing.medium }}
              >
                <Flex
                  justify="space-between"
                  align="center"
                  gap="medium"
                >
                  <StackedText
                    first={`${request.user?.name ?? 'Someone'} requests ${request.credential?.name ?? request.groupName} ${target}`}
                    firstPartialType="body2Bold"
                    firstColor="text"
                    second={`${request.reason || 'No reason given'} · ${approved} of ${request.approvalsRequired} approvals · lapses ${formatDeadline(request.pendingExpiresAt)}`}
                  />
                  <RequestStatusChip request={request} />
                </Flex>
              </Card>
            </Link>
          )
        })
      )}
    </Flex>
  )
}

const columnHelper = createColumnHelper<TemporaryCredentialFragment>()

function CredentialsTable({ isAdmin }: { isAdmin: boolean }) {
  const { data, loading, error } = useTemporaryCredentialsQuery({
    fetchPolicy: 'cache-and-network',
  })
  const credentials = useMemo(
    () => mapExistingNodes(data?.temporaryCredentials),
    [data?.temporaryCredentials]
  )

  const columns = useMemo(
    () => [
      columnHelper.accessor((c) => c, {
        id: 'name',
        header: 'Name',
        meta: { gridTemplate: 'minmax(180px, 1fr)' },
        cell: ({ getValue }) => (
          <StackedText
            first={getValue().name}
            firstPartialType="body2Bold"
            firstColor="text"
            second={getValue().description}
          />
        ),
      }),
      columnHelper.accessor((c) => c.groupName, {
        id: 'group',
        header: 'Group',
      }),
      columnHelper.accessor((c) => formatTargets(c), {
        id: 'targets',
        header: 'Grants',
      }),
      columnHelper.accessor((c) => c.duration, {
        id: 'duration',
        header: 'Duration',
      }),
      columnHelper.accessor((c) => c.approvalsRequired, {
        id: 'approvals',
        header: 'Approvals',
      }),
      columnHelper.accessor((c) => c.project?.name ?? '', {
        id: 'project',
        header: 'Project',
        meta: { truncate: true },
        cell: ({ getValue }) => getValue() || '-',
      }),
      columnHelper.accessor((c) => formatCredentialTags(c.tags), {
        id: 'tags',
        header: 'Tags',
        meta: { truncate: true },
        cell: ({ getValue }) => getValue() || '-',
      }),
      columnHelper.accessor(
        (c) =>
          (c.clusters ?? [])
            .map((tc) => tc?.cluster?.name)
            .filter(Boolean)
            .join(', '),
        {
          id: 'clusters',
          header: 'Clusters',
          meta: { truncate: true },
          cell: ({ getValue }) => getValue() || '-',
        }
      ),
      ...(isAdmin
        ? [
            columnHelper.accessor((c) => c, {
              id: 'actions',
              header: '',
              cell: ({ getValue }) => (
                <CredentialActions credential={getValue()} />
              ),
            }),
          ]
        : []),
    ],
    [isAdmin]
  )

  if (error)
    return (
      <GqlError
        header="Cannot load temporary credentials"
        error={error}
      />
    )
  if (!data && loading) return <LoadingIndicator />
  if (credentials.length === 0)
    return (
      <EmptyState
        message="No temporary credentials yet"
        description={
          isAdmin
            ? 'Create one to let users request time limited, approved access.'
            : 'You can neither request nor approve any temporary credentials.'
        }
      />
    )

  return (
    <Table
      fullHeightWrap
      data={credentials}
      columns={columns}
    />
  )
}

enum MenuKey {
  Edit = 'edit',
  Delete = 'delete',
}

function CredentialActions({
  credential,
}: {
  credential: TemporaryCredentialFragment
}) {
  const theme = useTheme()
  const [menuKey, setMenuKey] = useState<MenuKey | ''>('')
  const [mutation, { loading, error }] = useDeleteTemporaryCredentialMutation({
    variables: { id: credential.id },
    refetchQueries: ['TemporaryCredentials'],
    awaitRefetchQueries: true,
    onCompleted: () => setMenuKey(''),
  })

  return (
    <div onClick={(e) => e.stopPropagation()}>
      <MoreMenu onSelectionChange={(key) => setMenuKey(key as MenuKey)}>
        <ListBoxItem
          key={MenuKey.Edit}
          leftContent={<PencilIcon />}
          label="Edit"
          textValue="Edit"
        />
        <ListBoxItem
          key={MenuKey.Delete}
          leftContent={
            <TrashCanIcon color={theme.colors['icon-danger-critical']} />
          }
          label="Delete"
          textValue="Delete"
        />
      </MoreMenu>
      <TemporaryCredentialModal
        open={menuKey === MenuKey.Edit}
        credentialId={credential.id}
        onClose={() => setMenuKey('')}
      />
      <Confirm
        open={menuKey === MenuKey.Delete}
        close={() => setMenuKey('')}
        destructive
        label="Delete"
        loading={loading}
        error={error}
        submit={() => mutation().catch(() => {})}
        title="Delete temporary credential"
        text={
          <>
            Delete <Body2BoldP as="span">{credential.name}</Body2BoldP> and all
            of its requests?
          </>
        }
      />
    </div>
  )
}
