import {
  ICON_FRAME_ICON_SIZE,
  ArrowTopRightIcon,
  Button,
  Chip,
  ChipProps,
  Code,
  DownloadIcon,
  EditIcon,
  Flex,
  IconFrame,
  ListBoxItem,
  Modal,
  TrashCanIcon,
} from '@pluralsh/design-system'
import { createColumnHelper } from '@tanstack/react-table'
import capitalize from 'lodash/capitalize'
import { ComponentProps, ReactElement, useState } from 'react'
import { Link } from 'react-router-dom'

import { ColClusterContent } from 'components/cd/clusters/ClustersColumns'
import { MoreMenu } from 'components/utils/MoreMenu'
import { DateTimeCol } from 'components/utils/table/DateTimeCol'
import {
  Cluster,
  PrStatus,
  PullRequestFragment,
  ServiceDeployment,
} from 'generated/graphql'
import { Edge } from 'utils/graphql'

import { ProtectBadge } from 'components/cd/clusters/ProtectBadge'
import DecoratedName from 'components/cd/services/DecoratedName'
import { StretchedFlex } from 'components/utils/StretchedFlex'
import { BasicLink } from 'components/utils/typography/BasicLink'
import { getServiceDetailsPath } from 'routes/cdRoutesConsts'
import { downloadAsFile } from 'utils/file'
import { DeletePrModal } from './DeletePr'
import { PrSettingsModal } from './PrSettings'

enum MenuItemKey {
  None = '',
  Update = 'update',
  Delete = 'delete',
}

const columnHelper = createColumnHelper<Edge<PullRequestFragment>>()
interface ColServiceContentProps {
  serviceDeployment: Nullable<
    Pick<ServiceDeployment, 'id' | 'name' | 'protect' | 'deletedAt'>
  >
  cluster: Nullable<Pick<Cluster, 'id'>>
}

function ColServiceContent({
  serviceDeployment,
  cluster,
}: ColServiceContentProps): ReactElement<any> {
  const serviceLink = getServiceDetailsPath({
    clusterId: cluster?.id,
    serviceId: serviceDeployment?.id,
  })

  return (
    <DecoratedName
      suffix={
        <ProtectBadge
          isProtected={serviceDeployment?.protect}
          resource="service"
        />
      }
      deletedAt={serviceDeployment?.deletedAt}
    >
      <BasicLink
        as={Link}
        to={serviceLink}
        css={{ whiteSpace: 'nowrap' }}
      >
        {serviceDeployment?.name}
      </BasicLink>
    </DecoratedName>
  )
}

export const ColTitle = columnHelper.accessor(({ node }) => node?.title, {
  id: 'title',
  header: 'PR Title',
  meta: { truncate: true },
})

export function PrStatusChip({
  status,
  ...props
}: { status?: PrStatus | null } & ChipProps) {
  if (!status) return null

  let severity: ComponentProps<typeof Chip>['severity'] = 'neutral'

  switch (status) {
    case PrStatus.Open:
      severity = 'info'
      break
    case PrStatus.Closed:
      severity = 'critical'
      break
    case PrStatus.Merged:
      severity = 'success'
      break
  }

  return (
    <Chip
      severity={severity}
      {...props}
    >
      {capitalize(status)}
    </Chip>
  )
}

export const ColStatus = columnHelper.accessor(({ node }) => node?.status, {
  id: 'status',
  header: 'Status',
  cell: function Cell({ getValue }) {
    return <PrStatusChip status={getValue()} />
  },
})

export const ColCluster = columnHelper.accessor(
  ({ node }) => node?.cluster?.name,
  {
    id: 'cluster',
    header: 'Cluster',
    cell: function Cell({ row }) {
      return <ColClusterContent cluster={row.original?.node?.cluster} />
    },
  }
)

export const ColService = columnHelper.accessor(({ node }) => node, {
  id: 'service',
  header: 'Service',
  cell: function Cell({ row }) {
    return (
      <ColServiceContent
        serviceDeployment={row?.original?.node?.service}
        cluster={row?.original?.node?.cluster}
      />
    )
  },
})

export const ColCreator = columnHelper.accessor(({ node }) => node?.creator, {
  id: 'creator',
  header: 'Creator',
  cell: function Cell({ getValue }) {
    return <>{getValue()}</>
  },
})

export const ColLabels = columnHelper.accessor(
  ({ node }) => node?.labels?.join(', ') || '',
  {
    id: 'labels',
    header: 'Labels',
    meta: { truncate: true },
    cell: function Cell({ row: { original } }) {
      const labels = original.node?.labels

      return (
        <Flex
          gap="xsmall"
          flexWrap="wrap"
        >
          {labels?.map?.(
            (label) =>
              label && <Chip css={{ width: 'fit-content' }}>{label}</Chip>
          )}
        </Flex>
      )
    },
  }
)

export const ColPatch = columnHelper.accessor(({ node }) => node, {
  id: 'patch',
  header: 'Patch',
  meta: { gridTemplate: 'minmax(max-content, 1fr)' },
  cell: function Cell({ getValue }) {
    const { patch, title } = getValue() ?? {}
    const [modalOpen, setModalOpen] = useState(false)

    const filename =
      title?.replace(/[^a-zA-Z0-9- ]/g, '')?.replace(/\s+/g, '-') ??
      Date.now().toString()
    const handleDownload = () => {
      downloadAsFile(patch, `${filename}.patch`, 'text/plain')
    }

    return (
      patch && (
        <>
          <Flex gap="xsmall">
            <Button
              small
              floating
              onClick={() => setModalOpen(true)}
            >
              View Patch
            </Button>
          </Flex>
          <Modal
            header={
              <StretchedFlex>
                <span>patch content</span>
                <Button
                  small
                  floating
                  startIcon={<DownloadIcon />}
                  onClick={handleDownload}
                >
                  Download
                </Button>
              </StretchedFlex>
            }
            open={modalOpen}
            onClose={() => setModalOpen(false)}
            size="auto"
            css={{ minWidth: '50%', maxWidth: '80%' }}
          >
            <Code
              showHeader={false}
              language="diff"
              overflow="auto"
            >
              {patch}
            </Code>
          </Modal>
        </>
      )
    )
  },
})

export const ColInsertedAt = columnHelper.accessor(
  ({ node }) => node?.insertedAt,
  {
    id: 'insertedAt',
    header: 'Created',
    cell: function Cell({ getValue }) {
      return <DateTimeCol date={getValue()} />
    },
  }
)

export const ColActions = columnHelper.accessor(({ node }) => node, {
  id: 'actions',
  header: '',
  cell: function Cell({ table, getValue }) {
    const pullReq = getValue()
    const refetch = table.options?.meta?.refetch || (() => {})
    const [menuKey, setMenuKey] = useState<MenuItemKey>(MenuItemKey.None)

    if (!pullReq) {
      return null
    }

    return (
      <div
        onClick={(e) => e.stopPropagation()}
        css={{ alignItems: 'center', alignSelf: 'end', display: 'flex' }}
      >
        <IconFrame
          icon={<ArrowTopRightIcon color="icon-light" />}
          as="a"
          href={pullReq.url}
          target="_blank"
          rel="noopener noreferrer"
        />
        <MoreMenu onSelectionChange={(newKey) => setMenuKey(newKey)}>
          <ListBoxItem
            key={MenuItemKey.Update}
            leftContent={<EditIcon size={ICON_FRAME_ICON_SIZE.small} />}
            label="Update"
            textValue="Update"
          />
          <ListBoxItem
            destructive
            key={MenuItemKey.Delete}
            leftContent={
              <TrashCanIcon
                size={ICON_FRAME_ICON_SIZE.small}
                color="icon-danger"
              />
            }
            label="Delete"
            textValue="Delete"
          />
        </MoreMenu>
        {/* Modals */}
        <PrSettingsModal
          pr={pullReq}
          refetch={refetch}
          open={menuKey === MenuItemKey.Update}
          onClose={() => setMenuKey(MenuItemKey.None)}
        />
        <DeletePrModal
          pr={pullReq}
          refetch={refetch}
          open={menuKey === MenuItemKey.Delete}
          onClose={() => setMenuKey(MenuItemKey.None)}
        />
      </div>
    )
  },
})

// small suits compact tables, like the pull request modals of agent runs and threads
export const getColLinkout = (
  size?: ComponentProps<typeof IconFrame>['size']
) =>
  columnHelper.accessor(({ node }) => node?.url, {
    id: 'linkout',
    header: '',
    cell: function Cell({ getValue }) {
      const url = getValue()

      if (!url) return null
      return (
        <IconFrame
          clickable
          size={size}
          type="secondary"
          tooltip="View pull request"
          icon={<ArrowTopRightIcon color="icon-light" />}
          as={Link}
          to={url}
          target="_blank"
          rel="noopener noreferrer"
        />
      )
    },
  })

export const ColLinkout = getColLinkout()

export const prColumns = [
  ColTitle,
  ColStatus,
  ColCluster,
  ColService,
  ColCreator,
  ColLabels,
  ColPatch,
  ColInsertedAt,
  ColActions,
]
