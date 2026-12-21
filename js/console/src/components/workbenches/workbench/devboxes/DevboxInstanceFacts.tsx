import {
  Chip,
  CpuIcon,
  DatabaseIcon,
  RamIcon,
  Tooltip,
} from '@pluralsh/design-system'
import dayjs from 'dayjs'
import { DistroProviderIcon } from 'components/utils/ClusterDistro'
import {
  DevboxAgentType,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
} from 'generated/graphql'
import { ReactElement, ReactNode } from 'react'
import styled from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { billingBadgeLabel, toBillingMode } from './devboxCredentials'
import { isInstanceLive, isInstanceTerminal } from './devboxIdle'
import { DevboxResource, devboxResources } from './devboxSizing'

type InstanceDetail = { label: string; value: string; tooltip?: string }

// how long it's been up, or since it slept or ended
export function instanceUptime(
  instance: DevboxInstanceFragment,
  now: Date
): Nullable<InstanceDetail> {
  if (isInstanceLive(instance.status) && instance.awakeSince)
    return {
      label: 'Up',
      value: elapsed(instance.awakeSince, now),
      tooltip: `Awake since ${formatDateTime(instance.awakeSince)}`,
    }
  if (
    instance.status === DevboxInstanceStatus.Suspended &&
    instance.suspendedAt
  )
    return { label: 'Suspended', value: fromNow(instance.suspendedAt) }
  if (isInstanceTerminal(instance.status) && instance.completedAt)
    return { label: 'Ended', value: fromNow(instance.completedAt) }
  return null
}

// the labelled facts beside its size and cluster: what it's working on and who's watching
export function instanceDetails(
  instance: DevboxInstanceFragment
): InstanceDetail[] {
  const running = instance.runningThreads ?? 0
  const waiting = instance.waitingThreads ?? 0

  return [
    (running || waiting) && {
      label: 'Sessions',
      value: [running && `${running} running`, waiting && `${waiting} waiting`]
        .filter(Boolean)
        .join(', '),
    },
    instance.snapshot && {
      label: 'From snapshot',
      value: instance.snapshot.name || instance.snapshot.id.slice(0, 8),
    },
    (instance.viewerCount ?? 0) > 1 && {
      label: 'Watching',
      value: `${instance.viewerCount}`,
    },
  ].filter((d): d is InstanceDetail => !!d)
}

// e.g. "3d 4h", "2h 15m", "<1m"
function elapsed(from: string, now: Date) {
  const minutes = Math.max(0, dayjs(now).diff(from, 'minute'))
  const [d, h, m] = [
    Math.floor(minutes / 1440),
    Math.floor((minutes % 1440) / 60),
    minutes % 60,
  ]
  if (d) return h ? `${d}d ${h}h` : `${d}d`
  if (h) return m ? `${h}h ${m}m` : `${h}h`
  return m ? `${m}m` : '<1m'
}

const RESOURCE_ICONS = {
  cpu: CpuIcon,
  memory: RamIcon,
  disk: DatabaseIcon,
} as const satisfies Record<DevboxResource['kind'], unknown>

const DETAIL_ICON_SIZE = 12

type DetailGroup = { key: string; items: ReactNode }

const withTooltip = (
  key: string,
  tooltip: Nullable<string>,
  node: ReactElement
) =>
  tooltip ? (
    <Tooltip
      key={key}
      label={tooltip}
      placement="bottom"
    >
      {node}
    </Tooltip>
  ) : (
    node
  )

// the plan badges to show: a box with several agents shows only the current one's billing (when it's known), so a
// Codex session never shows a Claude plan
export function billingBadges(
  instance: Pick<
    DevboxInstanceFragment,
    'agentBilling' | 'agentConnections' | 'user'
  >,
  agent?: Nullable<DevboxAgentType>
): string[] {
  const billing = (instance.agentBilling ?? []).filter(isNonNullable)
  return (
    billing.length
      ? billing
      : (instance.agentConnections ?? [])
          .filter(isNonNullable)
          .map((c) => ({ agent: c.agent, billing: toBillingMode(c.billing) }))
  )
    .filter((b) => !agent || b.agent === agent)
    .map((b) => billingBadgeLabel(b, instance.user?.name))
    .filter(isNonNullable)
}

// how long it's been up | where it runs | its size | what it's doing | who pays
export function DevboxInstanceFacts({
  instance,
  agent,
  now,
}: {
  instance: DevboxInstanceFragment
  /** the agent being worked with: its plan is the one shown */
  agent?: Nullable<DevboxAgentType>
  now: Date
}) {
  const badges = billingBadges(instance, agent)

  const cluster = instance.devbox?.cluster
  const uptime = instanceUptime(instance, now)
  const resources = devboxResources(instance.devbox?.resources)
  const details = instanceDetails(instance)
  const detailGroups = (
    [
      uptime && {
        key: 'uptime',
        items: withTooltip(
          'uptime',
          uptime.tooltip,
          <span>
            {uptime.label} {uptime.value}
          </span>
        ),
      },
      cluster?.name && {
        key: 'cluster',
        items: (
          <DetailSC>
            <DistroProviderIcon
              distro={cluster.distro}
              provider={cluster.provider?.name}
              size={DETAIL_ICON_SIZE}
            />
            {cluster.name}
          </DetailSC>
        ),
      },
      !!resources.length && {
        key: 'size',
        items: resources.map(({ kind, value, label }) => {
          const Icon = RESOURCE_ICONS[kind]
          return withTooltip(
            kind,
            label,
            <DetailSC
              key={kind}
              aria-label={label}
            >
              <Icon
                size={DETAIL_ICON_SIZE}
                color="icon-xlight"
              />
              {value}
            </DetailSC>
          )
        }),
      },
      !!details.length && {
        key: 'details',
        items: details.map(({ label, value, tooltip }) =>
          withTooltip(
            label,
            tooltip,
            <DetailSC key={label}>
              <DetailLabelSC>{label}</DetailLabelSC>
              <span>{value}</span>
            </DetailSC>
          )
        ),
      },
      !!badges.length && {
        key: 'billing',
        items: badges.map((badge) => (
          <Chip
            key={badge}
            size="small"
            severity="info"
          >
            {badge}
          </Chip>
        )),
      },
    ] as (DetailGroup | '' | false | undefined)[]
  ).filter((g): g is DetailGroup => !!g)

  if (!detailGroups.length) return null
  return (
    <FactsSC>
      {detailGroups.map(({ key, items }) => (
        <FactGroupSC key={key}>{items}</FactGroupSC>
      ))}
    </FactsSC>
  )
}

// facts on a line, wrapping whole; each starts with a divider, and one that
// starts a line has its divider clipped off
const DIVIDER_SPACE = 25

export const FactsSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  flexWrap: 'wrap',
  rowGap: theme.spacing.xxsmall,
  minWidth: 0,
  overflow: 'hidden',
  color: theme.colors['text-light'],
}))

export const FactGroupSC = styled.span(({ theme }) => ({
  position: 'relative',
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  minWidth: 0,
  minHeight: 20,
  marginLeft: -DIVIDER_SPACE,
  marginRight: DIVIDER_SPACE,
  paddingLeft: DIVIDER_SPACE,
  '&::before': {
    content: '""',
    position: 'absolute',
    left: 12,
    width: 1,
    height: 12,
    backgroundColor: theme.colors['border-fill-two'],
  },
}))

const DetailSC = styled.span(({ theme }) => ({
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xxsmall,
  whiteSpace: 'nowrap',
}))

export const DetailLabelSC = styled.span(({ theme }) => ({
  color: theme.colors['text-xlight'],
}))
