import { useSetBreadcrumbs } from '@pluralsh/design-system'
import {
  useSidePanelWidth,
  useTopLevelSidePanel,
} from 'components/layout/TopLevelSidePanel'
import {
  DisplayButton,
  DisplayPanel,
  useDisplaySidecar,
} from 'components/utils/display/DisplayPanel'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { DETAILS_LIST_WIDTH } from 'components/workbenches/common/WorkbenchDetailsView'
import {
  useDevboxInstanceQuery,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { useEffect, useMemo, useState } from 'react'
import {
  Navigate,
  useOutletContext,
  useParams,
  useSearchParams,
} from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
  WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM,
  WORKBENCH_DEVBOX_INSTANCE_PARAM_ID,
  WORKBENCH_DEVBOX_NEW_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { mapExistingNodes } from 'utils/graphql'
import {
  getWorkbenchBreadcrumbs,
  WorkbenchOutletContext,
  WorkbenchPageLayout,
} from '../Workbench'
import {
  DevboxPanelTab,
  useDevboxPanel,
  useDevboxPanelAutoOpen,
} from './DevboxControlPanel'

const WIDE_PANEL_TABS = new Set<DevboxPanelTab>(['terminal', 'browser'])
import { isInstanceTerminal } from './devboxIdle'
import {
  forgetDevboxInstance,
  lastDevboxInstance,
  rememberDevboxInstance,
} from './devboxLastInstance'
import { DevboxInstanceView } from './DevboxInstanceView'
import { DevboxNewInstance } from './DevboxNewInstance'
import { DevboxThreadSwitchProvider } from './DevboxThreadSwitch'
import {
  DEFAULT_SESSIONS_DISPLAY,
  DevboxSessionsDisplay,
  hasSessionFilters,
  toSessionsView,
} from './devboxSessionsDisplay'
import { DevboxSessionsDisplayOptions } from './DevboxSessionsDisplayOptions'
import { buildThreadTree } from './devboxThreads'
import { extractPlans } from './devboxPlans'
import { publishDevboxPlans } from './devboxPlansStore'
import { selectOrderedEntities } from './devboxTimeline'
import { useDevboxTimelineStore } from './useDevboxTimeline'
import {
  DEVBOX_SWITCHER_PAGE_SIZE,
  DevboxSessionsSidebar,
  sortInstances,
} from './DevboxSessionsSidebar'

// the devboxes tab: reopens the instance (and thread) last open here, else the
// one the switcher would list first, if still live, unless the user asked to
// start a new one
export function DevboxWorkspace() {
  const { workbenchId } = useOutletContext<WorkbenchOutletContext>()

  return (
    <WorkbenchPageLayout
      showEditWorkbenchButton={false}
      sidebar={{
        kind: 'custom',
        width: DETAILS_LIST_WIDTH,
        content: (
          <DevboxSessionsSidebar
            workbenchId={workbenchId}
            instanceId={null}
          />
        ),
      }}
    >
      <DevboxLanding workbenchId={workbenchId} />
    </WorkbenchPageLayout>
  )
}

// an instance, under the workbench tabs: its sessions on the left,
// the session (or the browser, a file, or a diff) in the middle, and the VM's
// files, terminal and browser in the app's side panel on the right
export function DevboxInstancePage() {
  const { workbenchId, workbench } = useOutletContext<WorkbenchOutletContext>()
  const instanceId = useParams()[WORKBENCH_DEVBOX_INSTANCE_PARAM_ID] ?? ''
  const [params, setParams] = useSearchParams()
  const threadId = params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
  useEffect(() => {
    if (instanceId)
      rememberDevboxInstance(workbenchId, { instanceId, threadId })
  }, [workbenchId, instanceId, threadId])
  const { data } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const instance = data?.devboxInstance
  const instanceName = instance ? instance.name || instance.id.slice(0, 8) : ''

  useSetBreadcrumbs(
    useMemo(
      () => [
        ...getWorkbenchBreadcrumbs(workbench),
        {
          label: 'devboxes',
          url: getWorkbenchDevboxStartAbsPath({ workbenchId }),
        },
        ...(instanceName
          ? [
              {
                label: instanceName,
                url: getWorkbenchDevboxInstanceAbsPath({
                  workbenchId,
                  instanceId,
                }),
              },
            ]
          : []),
      ],
      [workbench, workbenchId, instanceId, instanceName]
    )
  )
  const [filters, setFilters] = useState(DEFAULT_SESSIONS_DISPLAY)
  const view = toSessionsView(params.get(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM))
  const state = { ...filters, view }
  const display: DevboxSessionsDisplay = {
    state,
    onChange: (next) => {
      setFilters(next)
      if (next.view === view) return
      setParams(
        (prev) => {
          const updated = new URLSearchParams(prev)
          if (next.view === 'details')
            updated.delete(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM)
          else updated.set(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM, next.view)
          return updated
        },
        { replace: true }
      )
    },
  }
  const { tab, isOpen: panelOpen } = useDevboxPanel()
  const { closeSidePanel } = useTopLevelSidePanel()
  const sidecar = useDisplaySidecar()
  // the session is left too narrow with both open, so the options stand aside
  // while the side panel is
  const optionsOpen = sidecar.isOpen && !panelOpen
  const toggleOptions = () => {
    if (optionsOpen || !sidecar.isOpen) sidecar.toggle()
    // not remembered as closed: the user only asked for the options
    if (!optionsOpen) closeSidePanel('devbox')
  }
  const ended = isInstanceTerminal(instance?.status)
  // the trees open what's picked in the main view, so they take the usual side panel width
  useSidePanelWidth(
    WIDE_PANEL_TABS.has(tab)
      ? { minWidth: 360, maxWidthVw: 70, initialWidthVw: 40 }
      : null
  )
  // a session's panel: the list and board are an overview, and the display
  // options take its place while they're open
  useDevboxPanelAutoOpen(
    instanceId,
    !!instance && view === 'details' && !sidecar.isOpen
  )
  // shared so the sidebar files each approval under the thread it's for
  const timeline = useDevboxTimelineStore(instanceId)
  // the panel and rail sit outside this tree, so they read plans from a store
  const sessionPlans = useMemo(
    () =>
      Object.fromEntries(
        Object.entries(timeline.store.sessions).map(([id, session]) => [
          id,
          extractPlans(selectOrderedEntities(session)),
        ])
      ),
    [timeline.store.sessions]
  )
  useEffect(() => {
    publishDevboxPlans(instanceId, sessionPlans)
  }, [instanceId, sessionPlans])
  useEffect(() => () => publishDevboxPlans(null, {}), [])

  return (
    <DevboxThreadSwitchProvider>
      <WorkbenchPageLayout
        showEditWorkbenchButton={false}
        {...((view === 'details' || !instance) && {
          sidebar: {
            kind: 'custom',
            width: DETAILS_LIST_WIDTH,
            content: (
              <DevboxSessionsSidebar
                workbenchId={workbenchId}
                instanceId={instanceId}
                timeline={timeline}
                display={display}
              />
            ),
          },
        })}
        sidecar={
          instance &&
          optionsOpen && (
            <DisplayPanel>
              <DevboxSessionsDisplayOptions
                display={display}
                tree={buildThreadTree(instance.threads)}
                ended={ended}
              />
            </DisplayPanel>
          )
        }
        headerActions={
          instance && (
            <DisplayButton
              showDot={hasSessionFilters(state, ended)}
              expanded={optionsOpen}
              onClick={toggleOptions}
            />
          )
        }
      >
        <DevboxInstanceView
          key={instanceId}
          instanceId={instanceId}
          timeline={timeline}
          display={display}
          // into the session, with its panel rather than the options
          onOpenSession={() => sidecar.isOpen && sidecar.toggle()}
        />
      </WorkbenchPageLayout>
    </DevboxThreadSwitchProvider>
  )
}

export function DevboxLanding({ workbenchId }: { workbenchId: string }) {
  const [params] = useSearchParams()
  const creating = params.has(WORKBENCH_DEVBOX_NEW_QUERY_PARAM)
  const last = useMemo(() => lastDevboxInstance(workbenchId), [workbenchId])
  const { data, error } = useWorkbenchDevboxInstancesQuery({
    variables: { id: workbenchId, first: DEVBOX_SWITCHER_PAGE_SIZE },
    skip: !workbenchId || creating,
    fetchPolicy: 'cache-and-network',
  })
  const instances = useMemo(
    () => sortInstances(mapExistingNodes(data?.workbench?.devboxInstances)),
    [data]
  )
  // the last instance may be older than the switcher's first page
  const listed = last && instances.find((i) => i.id === last.instanceId)
  const lookup = useDevboxInstanceQuery({
    variables: { id: last?.instanceId ?? '' },
    skip: creating || !data || !last || !!listed,
    fetchPolicy: 'cache-first',
  })
  const remembered = listed ?? lookup.data?.devboxInstance
  const lastLive = !!remembered && !isInstanceTerminal(remembered.status)
  // ended, or gone (deleted, or no longer readable): forget it
  const lastGone =
    !!last &&
    !!data &&
    !lastLive &&
    (!!listed || lookup.called) &&
    !lookup.loading
  useEffect(() => {
    if (lastGone) forgetDevboxInstance(workbenchId)
  }, [lastGone, workbenchId])

  if (creating || error) return <DevboxNewInstance workbenchId={workbenchId} />
  if (!data || (last && !listed && lookup.loading))
    return (
      <PaddedSC>
        <RectangleSkeleton
          $height={480}
          $width="100%"
        />
      </PaddedSC>
    )

  if (last && lastLive)
    return (
      <Navigate
        replace
        to={getWorkbenchDevboxInstanceAbsPath({
          workbenchId,
          instanceId: last.instanceId,
          threadId: last.threadId,
        })}
      />
    )
  const live = instances.find((i) => !isInstanceTerminal(i.status))
  return live ? (
    <Navigate
      replace
      to={getWorkbenchDevboxInstanceAbsPath({
        workbenchId,
        instanceId: live.id,
      })}
    />
  ) : (
    <DevboxNewInstance workbenchId={workbenchId} />
  )
}

const PaddedSC = styled.div(({ theme }) => ({
  padding: theme.spacing.large,
  width: '100%',
}))
