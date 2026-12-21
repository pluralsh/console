import { Button, ICON_FRAME_ICON_SIZE, PlusIcon } from '@pluralsh/design-system'
import { PAGE_TOOLBAR_HEIGHT } from 'components/layout/PageToolbar'
import { DragHandleSC } from 'components/ai/chatbot/SidePanelShared'
import { useResizablePane } from 'components/ai/chatbot/useResizeableChatPane'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { useDevboxInstanceQuery } from 'generated/graphql'
import { useSearchParams } from 'react-router-dom'
import {
  WORKBENCH_DEVBOX_POSITION_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { isInstanceLive, isInstanceTerminal } from './devboxIdle'
import { DevboxThreadList } from './DevboxThreadList'
import {
  useBeginDevboxThreadSwitch,
  useDevboxThreadSwitching,
} from './DevboxThreadSwitch'
import { buildThreadTree, NEW_SESSION, selectedThread } from './devboxThreads'
import { DevboxTimelineStoreApi } from './useDevboxTimeline'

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
// shared by the sidebar's header and the instance header so their bottom edges line up
export const DEVBOX_HEADER_HEIGHT = PAGE_TOOLBAR_HEIGHT

// Its sessions, beside the instance's view; the breadcrumb switches instance
export function DevboxSessionsSidebar({
  instanceId,
  timeline,
  pane: { calculatedPanelWidth, dragHandleProps, isDragging },
}: {
  instanceId: string
  timeline?: DevboxTimelineStoreApi
  pane: ReturnType<typeof useDevboxSessionsSidebarPane>
}) {
  return (
    <WrapperSC style={{ width: calculatedPanelWidth }}>
      <InstanceSessions
        instanceId={instanceId}
        timeline={timeline}
      />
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

// the top row, its bottom edge in line with the instance view's header
const SessionsHeaderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2Bold,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexShrink: 0,
  boxSizing: 'border-box',
  height: DEVBOX_HEADER_HEIGHT,
  padding: `0 ${theme.spacing.xsmall} 0 ${theme.spacing.medium}`,
  borderBottom: theme.borders.hairline,
  color: theme.colors.text,
}))

const ScrollSC = styled.div(({ theme }) => ({
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
  paddingBottom: theme.spacing.medium,
}))

const PaddedSC = styled.div(({ theme }) => ({ padding: theme.spacing.medium }))
