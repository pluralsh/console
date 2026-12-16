import { Chip } from '@pluralsh/design-system'
import {
  GroupedListBody,
  GroupRowChipsSC,
  GroupRowDateSC,
  GroupRowLinkSC,
  GroupRowSC,
  GroupRowPerson,
  GroupRowTextSC,
  WorkbenchGroupedList,
} from 'components/workbenches/common/WorkbenchGroupedList'
import { DevboxInstanceTinyFragment, PageInfoFragment } from 'generated/graphql'
import { getWorkbenchDevboxInstanceAbsPath } from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { formatDateTime } from 'utils/datetime'
import {
  groupInstances,
  instanceName,
  lastActive,
  sessionActivity,
} from './devboxInstances'
import {
  CONDITION_LABEL,
  conditionColor,
  ConditionIcon,
} from './DevboxInstanceStatusIcon'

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
        label: CONDITION_LABEL[key],
        icon: <ConditionIcon condition={key} />,
        color: conditionColor(key),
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

  return (
    <GroupRowSC>
      <GroupRowLinkSC
        to={to}
        aria-label={`Open instance: ${name}`}
      />
      <GroupRowTextSC>
        {name}
        {instance.shortSummary && (
          <SummarySC>{instance.shortSummary}</SummarySC>
        )}
      </GroupRowTextSC>
      <GroupRowChipsSC>
        {sessionActivity(instance).map((label) => (
          <Chip
            key={label}
            size="small"
            css={CHIP_CSS}
          >
            {label}
          </Chip>
        ))}
        {instance.devbox?.name && (
          <Chip
            size="small"
            truncateWidth={160}
            tooltip={`Devbox: ${instance.devbox.name}`}
          >
            {instance.devbox.name}
          </Chip>
        )}
      </GroupRowChipsSC>
      <GroupRowPerson user={instance.user} />
      <GroupRowDateSC>
        {formatDateTime(lastActive(instance), 'MMM D')}
      </GroupRowDateSC>
    </GroupRowSC>
  )
}

const CHIP_CSS = {
  flexShrink: 0,
  '& .children': { whiteSpace: 'nowrap' },
} as const

const SummarySC = styled.span(({ theme }) => ({
  marginLeft: theme.spacing.small,
  color: theme.colors['text-xlight'],
}))
