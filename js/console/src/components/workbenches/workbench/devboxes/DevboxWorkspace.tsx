import {
  Button,
  ICON_FRAME_ICON_SIZE,
  PlusIcon,
  useSetBreadcrumbs,
} from '@pluralsh/design-system'
import {
  useSidePanelWidth,
  useTopLevelSidePanel,
} from 'components/layout/TopLevelSidePanel'
import {
  DisplayButton,
  DisplayPanel,
  useDisplaySidecar,
} from 'components/utils/display/DisplayPanel'
import { useFetchPaginatedData } from 'components/utils/table/useFetchPaginatedData'
import { DETAILS_LIST_WIDTH } from 'components/workbenches/common/WorkbenchDetailsView'
import { WorkbenchMonitoringContent } from 'components/workbenches/common/WorkbenchMonitoringContent'
import { useDevboxInstanceQuery } from 'generated/graphql'
import { WorkbenchDevboxInstancesDocument } from 'generated/graphql-documents'
import { useEffect, useMemo, useState } from 'react'
import {
  Link,
  useOutletContext,
  useParams,
  useSearchParams,
} from 'react-router-dom'
import {
  getWorkbenchDevboxesAbsPath,
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
  WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM,
  WORKBENCH_DEVBOX_INSTANCE_PARAM_ID,
  WORKBENCH_DEVBOX_NEW_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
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

// the side panel gives way before the session gets narrower than this
const CHAT_MIN_WIDTH = 480
const WIDE_PANEL_TABS = new Set<DevboxPanelTab>(['terminal', 'browser'])
import { isInstanceTerminal } from './devboxIdle'
import { instanceName } from './devboxInstances'
import { DevboxInstancesOverview } from './DevboxInstancesOverview'
import { DevboxInstanceView } from './DevboxInstanceView'
import { DevboxNewInstance } from './DevboxNewInstance'
import { DevboxThreadSwitchProvider } from './DevboxThreadSwitch'
import {
  DEFAULT_SESSIONS_DISPLAY,
  DevboxSessionsDisplay,
  hasSessionFilters,
  toSessionsView,
  withSessionsView,
} from './devboxSessionsDisplay'
import { DevboxSessionsDisplayOptions } from './DevboxSessionsDisplayOptions'
import { buildThreadTree } from './devboxThreads'
import { extractPlans } from './devboxPlans'
import { publishDevboxPlans } from './devboxPlansStore'
import { selectOrderedEntities } from './devboxTimeline'
import { useDevboxTimelineStore } from './useDevboxTimeline'
import { useDevboxWorkbenchDeltas } from './useDevboxWorkbenchDeltas'
import {
  DEVBOX_SWITCHER_PAGE_SIZE,
  DevboxSessionsSidebar,
} from './DevboxSessionsSidebar'

const INSTANCES_KEY_PATH = ['workbench', 'devboxInstances']

// the devboxes tab: the workbench's instances, or the form to start one when
// there are none or the user asked to
export function DevboxWorkspace() {
  const { workbenchId } = useOutletContext<WorkbenchOutletContext>()
  const creating = useSearchParams()[0].has(WORKBENCH_DEVBOX_NEW_QUERY_PARAM)

  return creating ? (
    <WorkbenchPageLayout showEditWorkbenchButton={false}>
      <DevboxNewInstance workbenchId={workbenchId} />
    </WorkbenchPageLayout>
  ) : (
    <DevboxInstances
      key={workbenchId}
      workbenchId={workbenchId}
    />
  )
}

function DevboxInstances({ workbenchId }: { workbenchId: string }) {
  // the switcher's query, so an instance opens with its name already loaded
  const {
    data,
    loading,
    error,
    refetch,
    pageInfo,
    fetchingMore,
    fetchNextPage,
  } = useFetchPaginatedData(
    {
      query: WorkbenchDevboxInstancesDocument,
      keyPath: INSTANCES_KEY_PATH,
      pageSize: DEVBOX_SWITCHER_PAGE_SIZE,
      skip: !workbenchId,
    },
    { id: workbenchId }
  )
  useDevboxWorkbenchDeltas(workbenchId, { onInstanceListChange: refetch })
  const instances = data && mapExistingNodes(data.workbench?.devboxInstances)
  const empty = !error && instances?.length === 0

  return (
    <WorkbenchPageLayout
      showEditWorkbenchButton={false}
      headerActions={
        !empty && (
          <Button
            small
            secondary
            as={Link}
            to={getWorkbenchDevboxStartAbsPath({ workbenchId })}
            startIcon={<PlusIcon size={ICON_FRAME_ICON_SIZE.small} />}
          >
            New instance
          </Button>
        )
      }
    >
      {empty ? (
        <DevboxNewInstance workbenchId={workbenchId} />
      ) : (
        <WorkbenchMonitoringContent
          // live updates keep what's loaded current, so only a first load fails
          error={instances ? null : error}
          filterEmptyKind={null}
          onResetFilters={() => {}}
        >
          <DevboxInstancesOverview
            workbenchId={workbenchId}
            instances={instances}
            loading={loading}
            pageInfo={pageInfo}
            fetchingMore={fetchingMore}
            fetchNextPage={fetchNextPage}
          />
        </WorkbenchMonitoringContent>
      )}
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
  const { data, loading } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const instance = data?.devboxInstance
  const name = instance ? instanceName(instance) : ''

  useSetBreadcrumbs(
    useMemo(
      () => [
        ...getWorkbenchBreadcrumbs(workbench),
        {
          label: 'devboxes',
          url: getWorkbenchDevboxesAbsPath(workbenchId),
        },
        ...(name
          ? [
              {
                label: name,
                url: getWorkbenchDevboxInstanceAbsPath({
                  workbenchId,
                  instanceId,
                }),
              },
            ]
          : []),
      ],
      [workbench, workbenchId, instanceId, name]
    )
  )
  const [filters, setFilters] = useState(DEFAULT_SESSIONS_DISPLAY)
  // with no sessions to list yet, it opens on the prompt to start one
  const unstarted =
    !!instance &&
    !params.has(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM) &&
    buildThreadTree(instance.threads).length === 0
  const view = unstarted ? 'details' : toSessionsView(params)
  const state = { ...filters, view }
  const display: DevboxSessionsDisplay = {
    state,
    onChange: (next) => {
      setFilters(next)
      if (next.view === view) return
      setParams((prev) => withSessionsView(prev, next.view), { replace: true })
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
  useSidePanelWidth({
    ...(WIDE_PANEL_TABS.has(tab) && {
      minWidth: 360,
      maxWidthVw: 70,
      initialWidthVw: 40,
    }),
    minContentWidth: DETAILS_LIST_WIDTH + CHAT_MIN_WIDTH,
  })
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
        // a failed load keeps the switcher, to get to another instance
        {...((view === 'details' || (!instance && !loading)) && {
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
