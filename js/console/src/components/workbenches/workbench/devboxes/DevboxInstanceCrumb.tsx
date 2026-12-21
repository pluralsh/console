import {
  AddIcon,
  ListBoxFooterPlus,
  ListBoxItem,
} from '@pluralsh/design-system'
import { CrumbSelect } from 'components/layout/CrumbSelect'
import {
  DevboxForegroundState,
  DevboxInstanceTinyFragment,
  useDevboxInstanceQuery,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { useNavigate } from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { fromNow } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import { isInstanceTerminal } from './devboxIdle'
import { DevboxInstanceStatusIcon } from './DevboxInstanceStatusIcon'
import { useDevboxWorkbenchDeltas } from './useDevboxWorkbenchDeltas'

const PAGE_SIZE = 100
const DROPDOWN_WIDTH = 360

// what needs someone first, live ones next, ended ones last
const rank = (i: DevboxInstanceTinyFragment) =>
  i.needsReview || i.foregroundState === DevboxForegroundState.RequiresAction
    ? 0
    : isInstanceTerminal(i.status)
      ? 2
      : 1

const sortInstances = (instances: DevboxInstanceTinyFragment[]) =>
  instances.toSorted((a, b) => rank(a) - rank(b))

// The instance's breadcrumb: its name and liveness, switching to another of
// the workbench's instances in place
export function DevboxInstanceCrumb({
  workbenchId,
  instanceId,
}: {
  workbenchId: string
  instanceId: string
}) {
  const navigate = useNavigate()
  const { data, refetch } = useWorkbenchDevboxInstancesQuery({
    variables: { id: workbenchId, first: PAGE_SIZE },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  useDevboxWorkbenchDeltas(workbenchId, { onInstanceListChange: refetch })
  // an ended instance opened by link stays selectable while ended ones are hidden
  const { data: currentData } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const listed = mapExistingNodes(data?.workbench?.devboxInstances)
  const opened = currentData?.devboxInstance
  const instances = sortInstances(
    opened && !listed.some((i) => i.id === opened.id)
      ? [...listed, opened]
      : listed
  )
  const current = opened ?? instances.find((i) => i.id === instanceId)
  const name = (i: DevboxInstanceTinyFragment) => i.name || i.id.slice(0, 8)

  if (!current) return null

  return (
    <CrumbSelect
      ariaLabel="Devbox instance"
      label={
        <LabelSC>
          <DevboxInstanceStatusIcon
            instance={current}
            size={12}
          />
          {name(current)}
        </LabelSC>
      }
      selectedKey={instanceId}
      width={DROPDOWN_WIDTH}
      onSelectionChange={(key) =>
        navigate(
          getWorkbenchDevboxInstanceAbsPath({ workbenchId, instanceId: key })
        )
      }
      dropdownFooterFixed={
        <ListBoxFooterPlus
          leftContent={
            <AddIcon
              size={16}
              color="text-primary-accent"
            />
          }
          onClick={() =>
            navigate(getWorkbenchDevboxStartAbsPath({ workbenchId }))
          }
        >
          New instance
        </ListBoxFooterPlus>
      }
    >
      {instances.map((i) => (
        <ListBoxItem
          key={i.id}
          label={name(i)}
          textValue={name(i)}
          // the status is the icon's; the summary says what the box is doing
          description={
            <>
              {i.shortSummary && (
                <SummarySC title={i.shortSummary}>{i.shortSummary}</SummarySC>
              )}
              {[i.devbox?.name, fromNow(i.lastActivityAt ?? i.insertedAt)]
                .filter(Boolean)
                .join(' · ')}
            </>
          }
          leftContent={<DevboxInstanceStatusIcon instance={i} />}
        />
      ))}
    </CrumbSelect>
  )
}

const LabelSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  display: 'inline-flex',
  gap: theme.spacing.xxsmall,
}))

// the instance's one-sentence AI summary, clamped in case the model runs long
const SummarySC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  display: '-webkit-box',
  WebkitBoxOrient: 'vertical',
  WebkitLineClamp: 2,
  overflow: 'hidden',
  // the item's content sizes to max-content, so the summary needs a cap to wrap
  maxWidth: DROPDOWN_WIDTH - 80,
  marginBottom: theme.spacing.xxxsmall,
  color: theme.colors['text-light'],
  whiteSpace: 'normal',
}))
