import {
  CheckOutlineIcon,
  MoonIcon,
  StopIcon,
  WarningIcon,
} from '@pluralsh/design-system'
import { TRUNCATE } from 'components/utils/truncate'
import {
  GroupedListBody,
  GroupRowDateSC,
  GroupRowLinkSC,
  GroupRowRaisedSC,
  GroupRowSC,
  GroupRowTitleSC,
  ListGroup,
  WorkbenchGroupedList,
} from 'components/workbenches/common/WorkbenchGroupedList'
import { DevboxInstanceTinyFragment, PageInfoFragment } from 'generated/graphql'
import { getWorkbenchDevboxInstanceAbsPath } from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { formatShortAge } from 'utils/datetime'
import {
  groupInstances,
  InstanceGroupKey,
  instanceName,
  lastActive,
  sessionActivity,
} from './devboxInstances'
import { DevboxInstanceStatusIcon } from './DevboxInstanceStatusIcon'

const GROUPS: Record<
  InstanceGroupKey,
  Pick<ListGroup<string>, 'label' | 'icon' | 'color'>
> = {
  needsYou: {
    label: 'Needs you',
    icon: (
      <WarningIcon
        size={14}
        color="icon-warning"
      />
    ),
    color: 'icon-warning',
  },
  running: {
    label: 'Running',
    icon: (
      <CheckOutlineIcon
        size={14}
        color="icon-success"
      />
    ),
    color: 'icon-success',
  },
  suspended: {
    label: 'Suspended',
    icon: (
      <MoonIcon
        size={14}
        color="icon-xlight"
      />
    ),
    color: 'icon-xlight',
  },
  ended: {
    label: 'Ended',
    icon: (
      <StopIcon
        size={14}
        color="icon-xlight"
      />
    ),
    color: 'icon-xlight',
  },
}

// a workbench's instances by what they're doing, like the jobs list: each opens
// its sessions
export function DevboxInstancesOverview({
  workbenchId,
  instances,
  loading,
  pageInfo,
  fetchingMore,
  fetchNextPage,
}: {
  workbenchId: string
  // undefined until loaded
  instances: DevboxInstanceTinyFragment[] | undefined
  loading: boolean
  pageInfo: Nullable<PageInfoFragment>
  fetchingMore: boolean
  fetchNextPage: () => void
}) {
  const groups = instances && groupInstances(instances)

  return (
    <WorkbenchGroupedList
      groups={groups?.map(({ key, instances }) => ({
        key,
        count: instances.length,
        ...GROUPS[key],
      }))}
      loading={loading}
      noun="instances"
      emptyState={{
        searching: false,
        filtered: false,
        onResetFilters: () => {},
      }}
      renderGroup={({ key, count }, scrollEl) => (
        <GroupedListBody
          items={groups?.find((g) => g.key === key)?.instances ?? []}
          loading={false}
          count={count}
          // pages span the groups, so the next one loads from under the last
          pageInfo={key === groups?.at(-1)?.key ? pageInfo : undefined}
          fetchingMore={fetchingMore}
          fetchNextPage={fetchNextPage}
          scrollEl={scrollEl}
          getKey={(instance) => instance.id}
          renderRow={(instance) => (
            <InstanceRow
              instance={instance}
              to={getWorkbenchDevboxInstanceAbsPath({
                workbenchId,
                instanceId: instance.id,
              })}
            />
          )}
        />
      )}
    />
  )
}

function InstanceRow({
  instance,
  to,
}: {
  instance: DevboxInstanceTinyFragment
  to: string
}) {
  const name = instanceName(instance)
  const activity = sessionActivity(instance)
  const owner = instance.user?.name || instance.user?.email

  return (
    <GroupRowSC>
      <GroupRowLinkSC
        to={to}
        aria-label={`Open instance: ${name}`}
      />
      <GroupRowRaisedSC>
        <DevboxInstanceStatusIcon instance={instance} />
      </GroupRowRaisedSC>
      <GroupRowTitleSC>
        {name}
        {instance.shortSummary && (
          <SummarySC>{instance.shortSummary}</SummarySC>
        )}
      </GroupRowTitleSC>
      <RowMetaSC>
        {activity && <span>{activity}</span>}
        {instance.devbox?.name && <MetaSC>{instance.devbox.name}</MetaSC>}
        {owner && <MetaSC>{owner}</MetaSC>}
      </RowMetaSC>
      <GroupRowDateSC>{formatShortAge(lastActive(instance))}</GroupRowDateSC>
    </GroupRowSC>
  )
}

const SummarySC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  marginLeft: theme.spacing.small,
  color: theme.colors['text-xlight'],
}))

const RowMetaSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.medium,
  flexShrink: 0,
  color: theme.colors['text-xlight'],
  pointerEvents: 'none',
}))

const MetaSC = styled.span({ ...TRUNCATE, maxWidth: 160 })
