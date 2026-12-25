import {
  Chip,
  ChipProps,
  Flex,
  IconFrame,
  Modal,
  PrClosedIcon,
  PrMergedIcon,
  PrOpenIcon,
  Table,
} from '@pluralsh/design-system'
import { createColumnHelper } from '@tanstack/react-table'
import {
  ColInsertedAt,
  ColTitle,
  getColLinkout,
} from 'components/self-service/pr/queue/PrQueueColumns'
import {
  PrStatus,
  PullRequestBasicFragment,
  PullRequestFragment,
} from 'generated/graphql'
import { isEmpty } from 'lodash'
import { useState } from 'react'
import { DefaultTheme, useTheme } from 'styled-components'
import { Edge } from 'utils/graphql'
import { isNonNullable } from 'utils/isNonNullable'

const PR_STATUS_LABEL: Record<PrStatus, string> = {
  [PrStatus.Open]: 'Open',
  [PrStatus.Merged]: 'Merged',
  [PrStatus.Closed]: 'Closed',
}

type PullRequests = Nullable<
  ReadonlyArray<Nullable<{ status?: Nullable<PrStatus> }>>
>

// the most advanced status among a job's PRs
function jobPrStatus(prs: ReadonlyArray<{ status?: Nullable<PrStatus> }>) {
  return prs.some((pr) => pr.status === PrStatus.Merged)
    ? PrStatus.Merged
    : prs.some((pr) => pr.status === PrStatus.Open)
      ? PrStatus.Open
      : prs.some((pr) => pr.status === PrStatus.Closed)
        ? PrStatus.Closed
        : PrStatus.Open
}

export function PrStatusIcon({
  status,
  size,
}: {
  status: PrStatus
  size?: number
}) {
  const theme = useTheme()

  return status === PrStatus.Merged ? (
    <PrMergedIcon
      size={size}
      color={theme.colors['code-block-purple']}
    />
  ) : status === PrStatus.Closed ? (
    <PrClosedIcon
      size={size}
      color="icon-danger"
    />
  ) : (
    <PrOpenIcon
      size={size}
      color="icon-success"
    />
  )
}

export function WorkbenchJobPrIcon({
  pullRequests,
}: {
  pullRequests?: PullRequests
}) {
  const prs = pullRequests?.filter(isNonNullable) ?? []
  if (prs.length === 0)
    return (
      <span
        aria-hidden
        css={{ width: 24, flexShrink: 0 }}
      />
    )

  const status = jobPrStatus(prs)

  return (
    <IconFrame
      type="tertiary"
      size="small"
      textValue={`${PR_STATUS_LABEL[status]} pull request`}
      icon={<PrStatusIcon status={status} />}
    />
  )
}

export function WorkbenchPrStatusChip({
  status,
  fillLevel,
}: {
  status: Nullable<PrStatus>
  fillLevel?: ChipProps['fillLevel']
}) {
  if (!status) return null

  return (
    <Chip
      size="small"
      fillLevel={fillLevel}
    >
      <Flex
        gap="xsmall"
        align="center"
      >
        <PrStatusIcon
          status={status}
          size={12}
        />
        <span css={{ whiteSpace: 'nowrap' }}>{PR_STATUS_LABEL[status]}</span>
      </Flex>
    </Chip>
  )
}

const ColPrStatus = createColumnHelper<Edge<PullRequestFragment>>().accessor(
  ({ node }) => node?.status,
  {
    id: 'status',
    header: 'Status',
    cell: function Cell({ getValue }) {
      return <WorkbenchPrStatusChip status={getValue()} />
    },
  }
)

const PR_TABLE_COLUMNS = [
  ColTitle,
  ColPrStatus,
  ColInsertedAt,
  getColLinkout('small'),
]

// outranks the chip's own '&&' styles. Bare until hovered or focused, when its
// border shows that it opens something; the border stays, transparent, so
// showing it doesn't shift the line
const compactChipCss = (theme: DefaultTheme) => ({
  '&&&': {
    padding: '1px 6px',
    borderColor: 'transparent',
    backgroundColor: 'transparent',
    boxShadow: 'none',
    '&:hover': {
      borderColor: theme.colors.border,
      backgroundColor: theme.colors['fill-one-hover'],
    },
    '&:focus-visible': { borderColor: theme.colors['border-outline-focused'] },
  },
  '.children': { lineHeight: '16px' },
})

// A job's PRs as a chip: a single one by its number, opening it; several by
// their count, listed in a modal. Nothing renders without any.
export function WorkbenchJobPrChip({
  pullRequests,
  fillLevel,
  status,
  iconOnly = false,
  compact = false,
}: {
  pullRequests?: Nullable<ReadonlyArray<Nullable<PullRequestBasicFragment>>>
  fillLevel?: ChipProps['fillLevel']
  // the status the chip shows, instead of the most advanced of the PRs'
  status?: Nullable<PrStatus>
  // a single PR shows just its status icon (several still show their count),
  // for tight spaces; its number and title are in the tooltip
  iconOnly?: boolean
  // a little taller than a caption line, to sit inline in one, its border
  // only on hover
  compact?: boolean
}) {
  const theme = useTheme()
  const [modalOpen, setModalOpen] = useState(false)
  const prs = pullRequests?.filter(isNonNullable) ?? []
  if (isEmpty(prs)) return null

  const single = prs.length === 1 ? prs[0] : undefined
  const singleNumber = single?.url?.match(
    /\/(?:pull|pulls|merge_requests)\/(\d+)/
  )?.[1]
  const label = single
    ? singleNumber
      ? `#${singleNumber}`
      : 'PR'
    : `${prs.length} PRs`
  const showLabel = !(single && iconOnly)

  return (
    <>
      <Chip
        size="small"
        clickable
        fillLevel={fillLevel}
        css={compact ? compactChipCss(theme) : undefined}
        tooltip={
          single
            ? [showLabel ? null : label, single.title || single.url]
                .filter(Boolean)
                .join(' ')
            : 'View pull requests'
        }
        aria-label={showLabel ? undefined : `Pull request ${label}`}
        onClick={(e) => {
          e.preventDefault()
          e.stopPropagation()
          if (single) window.open(single.url, '_blank', 'noopener,noreferrer')
          else setModalOpen(true)
        }}
      >
        <Flex
          gap={compact ? 'xxsmall' : 'xsmall'}
          align="center"
        >
          <PrStatusIcon
            status={status ?? jobPrStatus(prs)}
            size={12}
          />
          {showLabel && <span css={{ whiteSpace: 'nowrap' }}>{label}</span>}
        </Flex>
      </Chip>
      {!single && (
        <Modal
          open={modalOpen}
          onClose={() => setModalOpen(false)}
          header="Pull requests"
          size="auto"
        >
          <Table
            data={prs.map((pr) => ({ node: pr }))}
            columns={PR_TABLE_COLUMNS}
          />
        </Modal>
      )}
    </>
  )
}
