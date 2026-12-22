import {
  Button,
  CloseIcon,
  ICON_FRAME_ICON_SIZE,
  IconFrame,
  ReloadIcon,
} from '@pluralsh/design-system'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { DistroProviderIcon } from 'components/utils/ClusterDistro'
import {
  DevboxInstanceFragment,
  DevboxInstanceTinyFragment,
  useSummarizeDevboxInstanceMutation,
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
  const { popToast } = useSimpleToast()
  const [summarize, { loading }] = useSummarizeDevboxInstanceMutation({
    variables: { id: instance.id },
    onError: (e) => popToast({ content: e.message, severity: 'danger' }),
  })
  const outdated = summaryOutdated(instance)

  return (
    <ShelfSC aria-label="Instance summary">
      <BodySC>
        {instance.summary ? (
          <TextSC>{instance.summary}</TextSC>
        ) : (
          <EmptySC>
            No summary yet. One is written once this instance's sessions have
            done some work, or you can write one now.
          </EmptySC>
        )}
        {instance.summarizedAt && (
          <MetaSC title={formatDateTime(instance.summarizedAt)}>
            Summarized {fromNow(instance.summarizedAt)}
            {outdated && ' · there has been activity since'}
          </MetaSC>
        )}
      </BodySC>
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
      <ActionsSC>
        <Button
          small
          tertiary
          loading={loading}
          startIcon={<ReloadIcon size={ICON_FRAME_ICON_SIZE.small} />}
          onClick={() => summarize()}
        >
          {instance.summary ? 'Refresh' : 'Summarize'}
        </Button>
        <IconFrame
          clickable
          size="small"
          aria-label="Close summary"
          tooltip="Close summary"
          icon={<CloseIcon />}
          onClick={onClose}
        />
      </ActionsSC>
    </ShelfSC>
  )
}

const ShelfSC = styled.section(({ theme }) => ({
  display: 'flex',
  alignItems: 'flex-start',
  gap: theme.spacing.medium,
  flexShrink: 0,
  maxHeight: 200,
  padding: `${theme.spacing.small} ${theme.spacing.large}`,
  backgroundColor: theme.colors['fill-zero'],
  borderBottom: theme.borders.hairline,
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

// the facts, divided from the summary by a hairline
const FactsSC = styled.dl(({ theme }) => ({
  borderLeft: theme.borders.hairline,
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  gap: theme.spacing.xxsmall,
  margin: 0,
  maxHeight: '100%',
  overflowY: 'auto',
  paddingLeft: theme.spacing.medium,
  width: 260,
}))

const FactSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'grid',
  gap: theme.spacing.small,
  gridTemplateColumns: '88px 1fr',
  dt: { color: theme.colors['text-xlight'] },
  dd: {
    color: theme.colors['text-light'],
    margin: 0,
    minWidth: 0,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
  },
}))

const InlineSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  display: 'inline-flex',
  gap: theme.spacing.xxsmall,
}))

const ActionsSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flexShrink: 0,
}))
