import { CloseIcon, IconFrame } from '@pluralsh/design-system'
import { DistroProviderIcon } from 'components/utils/ClusterDistro'
import {
  DevboxInstanceFragment,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'
import { ReactNode } from 'react'
import styled from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import { instanceDetails, instanceUptime } from './DevboxInstanceHeader'

type Fact = { label: string; value: ReactNode; tooltip?: string }

// where it runs, how long it's been up, what it's doing and who started it
export function instanceFacts(
  instance: DevboxInstanceFragment,
  now: Date
): Fact[] {
  const cluster = instance.devbox?.cluster
  const uptime = instanceUptime(instance, now)
  const facts: (Fact | '' | null | undefined)[] = [
    cluster?.name && {
      label: 'Cluster',
      value: (
        <InlineSC>
          <DistroProviderIcon
            distro={cluster.distro}
            provider={cluster.provider?.name}
            size={12}
          />
          {cluster.name}
        </InlineSC>
      ),
    },
    uptime && {
      label: uptime.label,
      value: uptime.value,
      tooltip: uptime.tooltip,
    },
    ...instanceDetails(instance),
    instance.user?.name && { label: 'Started by', value: instance.user.name },
    instance.insertedAt && {
      label: 'Started',
      value: fromNow(instance.insertedAt),
      tooltip: formatDateTime(instance.insertedAt),
    },
  ]
  return facts.filter((f): f is Fact => !!f)
}

// a summary older than the instance's latest activity no longer covers it
export const summaryOutdated = (
  instance: Pick<DevboxInstanceTinyFragment, 'summarizedAt' | 'lastActivityAt'>
) =>
  !!instance.summarizedAt &&
  !!instance.lastActivityAt &&
  new Date(instance.lastActivityAt) > new Date(instance.summarizedAt)

// the shelf under the instance header: what the box has been doing, written by
// AI from its sessions' titles and pull requests, beside the facts about it
// the header has no room for: where it runs, how long it's been up, who
// started it
export function DevboxInstanceSummary({
  instance,
  now,
  onClose,
}: {
  instance: DevboxInstanceFragment
  now: Date
  onClose: () => void
}) {
  const outdated = summaryOutdated(instance)

  // the summary, then the instance's facts in a row under it
  return (
    <ShelfSC aria-label="Instance summary">
      <TopSC>
        <BodySC>
          {instance.summary ? (
            <TextSC>{instance.summary}</TextSC>
          ) : (
            <EmptySC>
              No summary yet. One is written once this instance's sessions have
              done some work.
            </EmptySC>
          )}
          {instance.summarizedAt && (
            <MetaSC title={formatDateTime(instance.summarizedAt)}>
              Summarized {fromNow(instance.summarizedAt)}
              {outdated && ' · there has been activity since'}
            </MetaSC>
          )}
        </BodySC>
        <IconFrame
          clickable
          size="small"
          aria-label="Close summary"
          tooltip="Close summary"
          icon={<CloseIcon />}
          onClick={onClose}
          css={{ flexShrink: 0 }}
        />
      </TopSC>
      <FactsSC aria-label="Instance details">
        {instanceFacts(instance, now).map(({ label, value, tooltip }) => (
          <FactSC
            key={label}
            title={tooltip}
          >
            <dt>{label}</dt>
            <dd>{value}</dd>
          </FactSC>
        ))}
      </FactsSC>
    </ShelfSC>
  )
}

// the summary over the instance's facts, a hairline across the whole shelf
// between them
const ShelfSC = styled.section(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  maxHeight: 280,
  backgroundColor: theme.colors['fill-zero'],
  borderBottom: theme.borders.hairline,
}))

const TopSC = styled.div(({ theme }) => ({
  alignItems: 'flex-start',
  display: 'flex',
  flex: 1,
  gap: theme.spacing.medium,
  minHeight: 0,
  padding: `${theme.spacing.small} ${theme.spacing.large}`,
}))

const BodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  flex: 1,
  minWidth: 0,
  maxHeight: '100%',
  overflowY: 'auto',
}))

const TextSC = styled.p(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-light'],
  margin: 0,
  whiteSpace: 'pre-wrap',
}))

const EmptySC = styled.p(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
  margin: 0,
}))

const MetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
}))

// the facts in a row under the summary, wrapping as needed
const FactsSC = styled.dl(({ theme }) => ({
  borderTop: theme.borders.hairline,
  columnGap: theme.spacing.large,
  display: 'flex',
  flexShrink: 0,
  flexWrap: 'wrap',
  margin: 0,
  padding: `${theme.spacing.small} ${theme.spacing.large}`,
  rowGap: theme.spacing.xxsmall,
  '&:empty': { display: 'none' },
}))

const FactSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  alignItems: 'center',
  display: 'flex',
  gap: theme.spacing.xsmall,
  whiteSpace: 'nowrap',
  dt: { color: theme.colors['text-xlight'] },
  dd: { color: theme.colors['text-light'], margin: 0 },
}))

const InlineSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  display: 'inline-flex',
  gap: theme.spacing.xxsmall,
}))
