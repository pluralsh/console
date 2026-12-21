import { Button } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { navItemFill } from 'components/utils/sidebar/SidebarItem'
import { TRUNCATE } from 'components/utils/truncate'
import { CaptionP, Subtitle2H1 } from 'components/utils/typography/Text'
import {
  ListGroup,
  ListGroupHeader,
} from 'components/workbenches/common/WorkbenchGroupedList'
import {
  DevboxInstanceTinyFragment,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { useState } from 'react'
import { Link } from 'react-router-dom'
import {
  getWorkbenchAbsPath,
  getWorkbenchDevboxInstanceAbsPath,
  WORKBENCH_DEVBOXES_REL_PATH,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { fromNow } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import {
  DevboxInstanceCondition,
  DevboxInstanceStatusIcon,
  instanceCondition,
} from './devboxes/DevboxInstanceStatusIcon'
import { agentLabel } from './devboxes/devboxStartForm'
import { useDevboxWorkbenchDeltas } from './devboxes/useDevboxWorkbenchDeltas'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'

// live instances only; ended ones are on the devboxes page
const INSTANCES_LIMIT = 50
const PER_GROUP = 5

type DevboxGroup = 'needsReview' | 'running' | 'starting' | 'suspended'

// the main states, Linear-style: what needs someone first, then what's working
const GROUPS: {
  key: DevboxGroup
  label: string
  color: ListGroup<DevboxGroup>['color']
  conditions: DevboxInstanceCondition[]
}[] = [
  {
    key: 'needsReview',
    label: 'Needs review',
    color: 'icon-warning',
    conditions: ['needsYou'],
  },
  {
    key: 'running',
    label: 'Running',
    color: 'icon-success',
    conditions: ['running'],
  },
  {
    key: 'starting',
    label: 'Starting',
    color: 'icon-info',
    conditions: ['starting', 'resuming'],
  },
  {
    key: 'suspended',
    label: 'Suspended',
    color: 'icon-xlight',
    conditions: ['snapshotting', 'suspended'],
  },
]

type InstanceInput = Pick<
  DevboxInstanceTinyFragment,
  | 'status'
  | 'statusReason'
  | 'foregroundState'
  | 'needsReview'
  | 'lastActivityAt'
>

// the instances in each main state, most recently active first, skipping
// states with none (and ended instances, which have no group)
export function groupDevboxInstances<T extends InstanceInput>(instances: T[]) {
  return GROUPS.map((group) => ({
    ...group,
    instances: instances
      .filter((i) => group.conditions.includes(instanceCondition(i)))
      .toSorted((a, b) =>
        (b.lastActivityAt ?? '').localeCompare(a.lastActivityAt ?? '')
      ),
  })).filter((group) => group.instances.length > 0)
}

// A workbench's live devbox instances on its launch page, grouped by state
export function WorkbenchLaunchDevboxes({
  workbenchId,
}: {
  workbenchId: string
}) {
  const { data, previousData, loading, error, refetch } =
    useWorkbenchDevboxInstancesQuery({
      variables: { id: workbenchId, first: INSTANCES_LIMIT },
      skip: !workbenchId,
      fetchPolicy: 'cache-and-network',
      // a workbench MCP approval changes needsReview without an instance delta
      pollInterval: WORKBENCH_JOB_FALLBACK_POLL_INTERVAL,
    })
  useDevboxWorkbenchDeltas(workbenchId, { onInstanceListChange: refetch })
  const result = data ?? previousData
  const instances = mapExistingNodes(result?.workbench?.devboxInstances)
  const devboxesPath = `${getWorkbenchAbsPath(workbenchId)}/${WORKBENCH_DEVBOXES_REL_PATH}`

  const groups = groupDevboxInstances(instances)

  return (
    <SectionSC>
      <HeaderSC>
        <Subtitle2H1>Devboxes</Subtitle2H1>
        <Button
          small
          secondary
          as={Link}
          to={devboxesPath}
        >
          All devboxes
        </Button>
      </HeaderSC>
      {error ? (
        <GqlError error={error} />
      ) : !result && loading ? (
        <RectangleSkeleton
          $height={132}
          $width="100%"
        />
      ) : groups.length === 0 ? (
        <CaptionP $color="text-xlight">No devboxes running</CaptionP>
      ) : (
        <ListSC>
          {groups.map((group) => (
            <InstanceGroup
              key={group.key}
              workbenchId={workbenchId}
              group={group}
              devboxesPath={devboxesPath}
            />
          ))}
        </ListSC>
      )}
    </SectionSC>
  )
}

function InstanceGroup({
  workbenchId,
  group,
  devboxesPath,
}: {
  workbenchId: string
  group: (typeof GROUPS)[number] & { instances: DevboxInstanceTinyFragment[] }
  devboxesPath: string
}) {
  const [open, setOpen] = useState(true)
  const hidden = group.instances.length - PER_GROUP

  return (
    <div>
      <ListGroupHeader
        group={{
          key: group.key,
          label: group.label,
          color: group.color,
          count: group.instances.length,
          icon: <DevboxInstanceStatusIcon instance={group.instances[0]} />,
        }}
        collapsed={!open}
        onToggle={() => setOpen((o) => !o)}
      />
      {open && (
        <>
          {group.instances.slice(0, PER_GROUP).map((instance) => (
            <RowSC
              key={instance.id}
              to={getWorkbenchDevboxInstanceAbsPath({
                workbenchId,
                instanceId: instance.id,
              })}
            >
              <DevboxInstanceStatusIcon instance={instance} />
              <RowBodySC>
                <RowTitleSC>
                  {instance.name || instance.shortSummary || 'Devbox'}
                </RowTitleSC>
                <RowMetaSC>
                  {[
                    instance.name && instance.shortSummary,
                    agentLabel(instance.agent),
                    instance.lastActivityAt && fromNow(instance.lastActivityAt),
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                </RowMetaSC>
              </RowBodySC>
            </RowSC>
          ))}
          {hidden > 0 && (
            <MoreLinkSC to={devboxesPath}>{hidden} more</MoreLinkSC>
          )}
        </>
      )}
    </div>
  )
}

const SectionSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  minWidth: 0,
}))

const HeaderSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  gap: theme.spacing.medium,
  justifyContent: 'space-between',
}))

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
}))

// the compact jobs list's rows, so the two columns read alike
const RowSC = styled(Link)(({ theme }) => ({
  alignItems: 'center',
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors.text,
  display: 'flex',
  gap: theme.spacing.small,
  margin: `0 ${theme.spacing.xsmall}`,
  padding: `${theme.spacing.xsmall} ${theme.spacing.xsmall}`,
  textDecoration: 'none',
  '&:hover': { background: navItemFill(theme, 'hover') },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const RowBodySC = styled.span(({ theme }) => ({
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
  minWidth: 0,
}))

const RowTitleSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2,
  ...TRUNCATE,
}))

const RowMetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  color: theme.colors['text-xlight'],
}))

const MoreLinkSC = styled(Link)(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  display: 'block',
  padding: `${theme.spacing.xxsmall} ${theme.spacing.medium}`,
  textDecoration: 'none',
  '&:hover': { color: theme.colors.text },
}))
