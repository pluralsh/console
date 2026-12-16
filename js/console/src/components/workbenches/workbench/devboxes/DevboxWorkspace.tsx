import { useSetBreadcrumbs } from '@pluralsh/design-system'
import { useSidePanelWidth } from 'components/layout/TopLevelSidePanel'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import {
  useDevboxInstanceQuery,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { useEffect, useMemo } from 'react'
import {
  Navigate,
  useOutletContext,
  useParams,
  useSearchParams,
} from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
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
import { extractPlans } from './devboxPlans'
import { publishDevboxPlans } from './devboxPlansStore'
import { selectOrderedEntities } from './devboxTimeline'
import { useDevboxTimelineStore } from './useDevboxTimeline'
import {
  DEVBOX_SWITCHER_PAGE_SIZE,
  DevboxSessionsSidebar,
  useDevboxSessionsSidebarPane,
  sortInstances,
} from './DevboxSessionsSidebar'

// the devboxes tab: reopens the instance (and thread) last open here, else the
// one the switcher would list first, if still live, unless the user asked to
// start a new one
export function DevboxWorkspace() {
  const { workbenchId } = useOutletContext<WorkbenchOutletContext>()
  const pane = useDevboxSessionsSidebarPane()

  return (
    <WorkbenchPageLayout
      showEditWorkbenchButton={false}
      sidebar={{
        kind: 'custom',
        width: pane.calculatedPanelWidth,
        resizing: pane.isDragging,
        content: (
          <DevboxSessionsSidebar
            workbenchId={workbenchId}
            instanceId={null}
            pane={pane}
          />
        ),
      }}
    >
      <DevboxLanding workbenchId={workbenchId} />
    </WorkbenchPageLayout>
  )
}

// an instance, outside the workbench tabs like a job: its sessions on the left,
// the session (or the browser, a file, or a diff) in the middle, and the VM's
// files, terminal and browser in the app's side panel on the right
export function DevboxInstancePage() {
  const { workbenchId, workbench } = useOutletContext<WorkbenchOutletContext>()
  const instanceId = useParams()[WORKBENCH_DEVBOX_INSTANCE_PARAM_ID] ?? ''
  const threadId = useSearchParams()[0].get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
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
  const { tab } = useDevboxPanel()
  // the trees open what's picked in the main view, so they take the usual side panel width
  useSidePanelWidth(
    WIDE_PANEL_TABS.has(tab)
      ? { minWidth: 360, maxWidthVw: 70, initialWidthVw: 40 }
      : null
  )
  useDevboxPanelAutoOpen(instanceId, !!instance)
  // shared so the sidebar files each approval under the thread it's for
  const timeline = useDevboxTimelineStore(instanceId)
  const sidebarPane = useDevboxSessionsSidebarPane()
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
      <PageSC>
        <DevboxSessionsSidebar
          workbenchId={workbenchId}
          instanceId={instanceId}
          timeline={timeline}
          pane={sidebarPane}
        />
        <DevboxInstanceView
          key={instanceId}
          instanceId={instanceId}
          timeline={timeline}
        />
      </PageSC>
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

const PageSC = styled.div({
  display: 'flex',
  alignItems: 'stretch',
  height: '100%',
  minHeight: 0,
  minWidth: 0,
})

const PaddedSC = styled.div(({ theme }) => ({
  padding: theme.spacing.large,
  width: '100%',
}))
