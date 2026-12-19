import {
  AddIcon,
  Button,
  ICON_FRAME_ICON_SIZE,
  ListBoxFooterPlus,
  ListBoxItem,
  PlusIcon,
  Select,
} from '@pluralsh/design-system'
import { PAGE_TOOLBAR_HEIGHT } from 'components/layout/PageToolbar'
import { DragHandleSC } from 'components/ai/chatbot/SidePanelShared'
import { useResizablePane } from 'components/ai/chatbot/useResizeableChatPane'
import { GqlError } from 'components/utils/Alert'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { WorkbenchEmptyAddButton } from 'components/workbenches/common/WorkbenchEmptyState'
import {
  DevboxForegroundState,
  DevboxInstanceTinyFragment,
  useDevboxInstanceQuery,
  useWorkbenchDevboxInstancesQuery,
  useWorkbenchDevboxesQuery,
} from 'generated/graphql'
import { useNavigate, useSearchParams } from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
  WORKBENCH_DEVBOX_POSITION_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { fromNow } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import { isInstanceLive, isInstanceTerminal } from './devboxIdle'
import { DevboxInstanceStatusIcon } from './DevboxInstanceStatusIcon'
import { DevboxThreadList } from './DevboxThreadList'
import {
  useBeginDevboxThreadSwitch,
  useDevboxThreadSwitching,
} from './DevboxThreadSwitch'
import { buildThreadTree, NEW_SESSION, selectedThread } from './devboxThreads'
import { DevboxTimelineStoreApi } from './useDevboxTimeline'
import { useDevboxWorkbenchDeltas } from './useDevboxWorkbenchDeltas'

export const DEVBOX_SESSIONS_SIDEBAR_WIDTH = 280
const DEVBOX_SESSIONS_SIDEBAR_MAX_WIDTH_VW = 50

// owned by the page, which may hand the sidebar's width to its layout; one
// stored width for every devbox page, so it stays put moving between them
export const useDevboxSessionsSidebarPane = () =>
  useResizablePane(
    DEVBOX_SESSIONS_SIDEBAR_WIDTH,
    DEVBOX_SESSIONS_SIDEBAR_MAX_WIDTH_VW,
    undefined,
    { storageKey: 'devbox-sessions-sidebar-width', handleEdge: 'right' }
  )
// shared by the sidebar's switcher and the instance header so their bottom edges line up
export const DEVBOX_HEADER_HEIGHT = PAGE_TOOLBAR_HEIGHT

export const DEVBOX_SWITCHER_PAGE_SIZE = 100
const DEVBOX_SWITCHER_DROPDOWN_WIDTH = 360

// live instances first, ended ones last
const rank = (i: DevboxInstanceTinyFragment) =>
  i.foregroundState === DevboxForegroundState.RequiresAction
    ? 0
    : isInstanceTerminal(i.status)
      ? 2
      : 1

export const sortInstances = (instances: DevboxInstanceTinyFragment[]) =>
  instances.toSorted((a, b) => rank(a) - rank(b))

export function DevboxSessionsSidebar({
  workbenchId,
  instanceId,
  timeline,
  pane: { calculatedPanelWidth, dragHandleProps, isDragging },
}: {
  workbenchId: string
  instanceId: Nullable<string>
  timeline?: DevboxTimelineStoreApi
  pane: ReturnType<typeof useDevboxSessionsSidebarPane>
}) {
  const navigate = useNavigate()
  // with no instances yet the main view is the new instance form (or, with no
  // devbox attached, the way to attach one), so the picker and the add button
  // grey out rather than lead back to it
  const { data: devboxData } = useWorkbenchDevboxesQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  const { data: instancesData } = useWorkbenchDevboxInstancesQuery({
    variables: { id: workbenchId, first: DEVBOX_SWITCHER_PAGE_SIZE },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  const noDevboxes =
    !!devboxData && !devboxData.workbench?.devboxes?.some(Boolean)
  const noInstances =
    !instanceId &&
    !!instancesData &&
    !mapExistingNodes(instancesData.workbench?.devboxInstances).length
  return (
    <WrapperSC style={{ width: calculatedPanelWidth }}>
      <InstanceSwitcher
        workbenchId={workbenchId}
        instanceId={instanceId}
        disabled={noInstances}
      />
      {instanceId ? (
        <InstanceSessions
          instanceId={instanceId}
          timeline={timeline}
        />
      ) : (
        // like monitoring's empty sections: the next step, not a hint
        <PaddedSC>
          <WorkbenchEmptyAddButton
            onClick={() =>
              navigate(getWorkbenchDevboxStartAbsPath({ workbenchId }))
            }
            disabledReason={
              noDevboxes
                ? 'Attach a devbox to this workbench to start instances'
                : noInstances
                  ? 'Start your first instance with the form'
                  : undefined
            }
          >
            New instance
          </WorkbenchEmptyAddButton>
        </PaddedSC>
      )}
      <DragHandleSC
        tabIndex={0}
        role="separator"
        aria-orientation="vertical"
        aria-label="Resize sessions sidebar"
        $isDragging={isDragging}
        css={{ left: 'auto', right: 0 }}
        {...dragHandleProps}
      />
    </WrapperSC>
  )
}

function InstanceSwitcher({
  workbenchId,
  instanceId,
  disabled,
}: {
  workbenchId: string
  instanceId: Nullable<string>
  disabled: boolean
}) {
  const navigate = useNavigate()
  const { data, error, refetch } = useWorkbenchDevboxInstancesQuery({
    variables: { id: workbenchId, first: DEVBOX_SWITCHER_PAGE_SIZE },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  useDevboxWorkbenchDeltas(workbenchId, { onInstanceListChange: refetch })
  // an ended instance opened by link stays selectable while ended ones are hidden
  const { data: currentData } = useDevboxInstanceQuery({
    variables: { id: instanceId ?? '' },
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
  const current = instances.find((i) => i.id === instanceId)

  // the error sits under the fixed-height header, which would clip it
  return (
    <>
      <HeaderSC>
        <Select
          label="Select an instance"
          size="small"
          // wider than the sidebar, so each instance's short summary has room to read
          width={DEVBOX_SWITCHER_DROPDOWN_WIDTH}
          isDisabled={disabled}
          selectedKey={instanceId ?? null}
          leftContent={
            current && <DevboxInstanceStatusIcon instance={current} />
          }
          onSelectionChange={(key) =>
            navigate(
              getWorkbenchDevboxInstanceAbsPath({
                workbenchId,
                instanceId: `${key}`,
              })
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
              label={i.name || i.id.slice(0, 8)}
              // the status is the icon's; the summary says what the box is doing
              description={
                <>
                  {i.shortSummary && (
                    <SummarySC title={i.shortSummary}>
                      {i.shortSummary}
                    </SummarySC>
                  )}
                  {[i.devbox?.name, fromNow(i.lastActivityAt ?? i.insertedAt)]
                    .filter(Boolean)
                    .join(' · ')}
                </>
              }
              leftContent={<DevboxInstanceStatusIcon instance={i} />}
            />
          ))}
        </Select>
      </HeaderSC>
      {error && (
        <PaddedSC>
          <GqlError error={error} />
        </PaddedSC>
      )}
    </>
  )
}

function InstanceSessions({
  instanceId,
  timeline,
}: {
  instanceId: string
  timeline?: DevboxTimelineStoreApi
}) {
  const [params, setParams] = useSearchParams()
  const threadId = params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
  // shares the instance view's query, so this costs no extra request
  const { data, loading } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    fetchPolicy: 'cache-first',
  })
  const instance = data?.devboxInstance
  // shown as selected from the click, before the router applies it
  const switching = useDevboxThreadSwitching()
  const beginSwitch = useBeginDevboxThreadSwitch()
  // a history entry per thread opened, so back walks back through them
  const select = (id: string) => {
    beginSwitch(id)
    setParams((prev) => {
      const next = new URLSearchParams(prev)
      next.set(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM, id)
      next.delete(WORKBENCH_DEVBOX_POSITION_QUERY_PARAM)
      return next
    })
  }

  if (!instance)
    return loading ? (
      <PaddedSC>
        <RectangleSkeleton
          $height={120}
          $width="100%"
        />
      </PaddedSC>
    ) : null

  const live = isInstanceLive(instance.status)
  // without threads the instance view already shows the new-session composer
  const hasThreads = buildThreadTree(instance.threads).length > 0
  return (
    <>
      <SessionsHeaderSC>
        <span>Sessions</span>
        {/* an ended instance can't start sessions */}
        {hasThreads && !isInstanceTerminal(instance.status) && (
          <Button
            small
            tertiary
            startIcon={<PlusIcon size={ICON_FRAME_ICON_SIZE.small} />}
            onClick={() => select(NEW_SESSION)}
          >
            New session
          </Button>
        )}
      </SessionsHeaderSC>
      <ScrollSC>
        <DevboxThreadList
          instance={instance}
          timeline={timeline?.store}
          selectedThreadId={
            selectedThread(instance.threads, switching ?? threadId)?.id
          }
          onSelect={select}
          disabled={!live}
        />
      </ScrollSC>
    </>
  )
}

const WrapperSC = styled.div(({ theme }) => ({
  alignSelf: 'stretch',
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  // fixed width: a full-width main view (eg a load error) can't squeeze it
  flexShrink: 0,
  height: '100%',
  minHeight: 0,
  overflow: 'hidden',
  // the drag handle sits on the right edge
  position: 'relative',
}))

const HeaderSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'center',
  flexShrink: 0,
  boxSizing: 'border-box',
  height: DEVBOX_HEADER_HEIGHT,
  padding: `0 ${theme.spacing.medium}`,
  borderBottom: theme.borders.hairline,
}))

const SessionsHeaderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  padding: `${theme.spacing.small} ${theme.spacing.xsmall} ${theme.spacing.xxsmall} ${theme.spacing.medium}`,
  color: theme.colors['text-xlight'],
}))

const ScrollSC = styled.div(({ theme }) => ({
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
  paddingBottom: theme.spacing.medium,
}))

const PaddedSC = styled.div(({ theme }) => ({ padding: theme.spacing.medium }))

// the instance's one-sentence AI summary (the long one is in the header's
// shelf), clamped in case the model runs long
const SummarySC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  display: '-webkit-box',
  WebkitBoxOrient: 'vertical',
  WebkitLineClamp: 2,
  overflow: 'hidden',
  // the item's content sizes to max-content, so the summary needs a cap to wrap
  maxWidth: DEVBOX_SWITCHER_DROPDOWN_WIDTH - 80,
  marginBottom: theme.spacing.xxxsmall,
  color: theme.colors['text-light'],
  whiteSpace: 'normal',
}))
