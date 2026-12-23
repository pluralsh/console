import { Button, Chip, CodeIcon } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { CaptionP, Subtitle2H1 } from 'components/utils/typography/Text'
import { ListGroupHeader } from 'components/workbenches/common/WorkbenchGroupedList'
import { WorkbenchJobPrChip } from 'components/workbenches/common/WorkbenchJobPrIcon'
import {
  DevboxInstanceTinyFragment,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { useState } from 'react'
import { Link } from 'react-router-dom'
import {
  getWorkbenchDevboxesAbsPath,
  getWorkbenchDevboxInstanceAbsPath,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { mapExistingNodes } from 'utils/graphql'
import { DevboxInstanceStatusIcon } from './devboxes/DevboxInstanceStatusIcon'
import {
  DevboxGroupDef,
  groupDevboxInstances,
} from './devboxes/devboxInstanceGroups'
import { useDevboxWorkbenchDeltas } from './devboxes/useDevboxWorkbenchDeltas'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'
import {
  CompactRowLinkSC,
  CompactRowRaisedSC,
  CompactRowSC,
  CompactRowTail,
  CompactRowTitleSC,
} from './WorkbenchCompactJobs'

// live instances only; ended ones are on the devboxes page
const INSTANCES_LIMIT = 50
const PER_GROUP = 5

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
  const devboxesPath = getWorkbenchDevboxesAbsPath(workbenchId)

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
  group: DevboxGroupDef & { instances: DevboxInstanceTinyFragment[] }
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
            <CompactRowSC key={instance.id}>
              <CompactRowLinkSC
                to={getWorkbenchDevboxInstanceAbsPath({
                  workbenchId,
                  instanceId: instance.id,
                })}
                aria-label={`View ${instance.name || 'devbox'}`}
              />
              <CompactRowTitleSC>
                {instance.shortSummary || (
                  <UntitledSC>No summary yet</UntitledSC>
                )}
              </CompactRowTitleSC>
              {/* above the row's link, so opening a PR doesn't also open the devbox */}
              <CompactRowRaisedSC>
                {instance.name && (
                  <Chip
                    size="small"
                    fillLevel={1}
                    icon={<CodeIcon />}
                    truncateWidth={120}
                    // just a label: clicks fall through to the row's link
                    css={{ '&&': { pointerEvents: 'none' } }}
                  >
                    {instance.name}
                  </Chip>
                )}
                <WorkbenchJobPrChip
                  pullRequests={instance.pullRequests}
                  fillLevel={0}
                  iconOnly
                />
              </CompactRowRaisedSC>
              <CompactRowTail
                user={instance.user}
                date={instance.insertedAt}
              />
            </CompactRowSC>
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

const UntitledSC = styled.span(({ theme }) => ({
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
