import { useSetBreadcrumbs } from '@pluralsh/design-system'
import { useSidePanelWidth } from 'components/layout/TopLevelSidePanel'
import { useDevboxInstanceQuery } from 'generated/graphql'
import { useCallback, useEffect, useLayoutEffect, useMemo } from 'react'
import { useOutletContext, useParams, useSearchParams } from 'react-router-dom'
import {
  getWorkbenchDevboxesAbsPath,
  WORKBENCH_DEVBOX_INSTANCE_PARAM_ID,
  WORKBENCH_DEVBOX_NEW_QUERY_PARAM,
  WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM,
  WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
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
import { DevboxInstanceCrumb } from './DevboxInstanceCrumb'
import { DevboxInstanceList } from './DevboxInstanceList'
import { DevboxInstanceView } from './DevboxInstanceView'
import { DevboxNewInstance } from './DevboxNewInstance'
import { isLaunchPreview } from './DevboxLaunchPreview'
import { lastDevboxThread, rememberDevboxThread } from './devboxLastThread'
import { DevboxThreadSwitchProvider } from './DevboxThreadSwitch'
import { NEW_SESSION } from './devboxThreads'
import { extractPlans } from './devboxPlans'
import { publishDevboxPlans } from './devboxPlansStore'
import { selectOrderedEntities } from './devboxTimeline'
import { useDevboxTimelineStore } from './useDevboxTimeline'
import {
  DevboxSessionsSidebar,
  useDevboxSessionsSidebarPane,
} from './DevboxSessionsSidebar'

const WIDE_PANEL_TABS = new Set<DevboxPanelTab>(['terminal', 'browser'])

// the devboxes tab: the workbench's instances, with the form starting one in a
// modal over them while the url asks for it (`?new`, see getWorkbenchDevboxStartAbsPath)
export function DevboxWorkspace() {
  const { workbenchId } = useOutletContext<WorkbenchOutletContext>()
  const [params, setParams] = useSearchParams()
  const creating = params.has(WORKBENCH_DEVBOX_NEW_QUERY_PARAM)
  const closeForm = useCallback(
    () =>
      setParams(
        (prev) => {
          const next = new URLSearchParams(prev)
          next.delete(WORKBENCH_DEVBOX_NEW_QUERY_PARAM)
          next.delete(WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM)
          next.delete(WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM)
          return next
        },
        { replace: true }
      ),
    [setParams]
  )

  // the dev-only launch preview plays the whole launch, so it keeps a page
  if (creating && isLaunchPreview(params))
    return (
      <WorkbenchPageLayout>
        <DevboxNewInstance workbenchId={workbenchId} />
      </WorkbenchPageLayout>
    )

  return (
    <>
      <DevboxInstanceList workbenchId={workbenchId} />
      {creating && (
        <DevboxNewInstance
          workbenchId={workbenchId}
          onClose={closeForm}
        />
      )}
    </>
  )
}

// an instance, outside the workbench tabs like a job: its sessions on the left,
// the session (or the browser, a file, or a diff) in the middle, and the VM's
// files, terminal and browser in the app's side panel on the right
export function DevboxInstancePage() {
  const { workbenchId, workbench } = useOutletContext<WorkbenchOutletContext>()
  const instanceId = useParams()[WORKBENCH_DEVBOX_INSTANCE_PARAM_ID] ?? ''
  const [params, setParams] = useSearchParams()
  const threadId = params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
  // remembers the thread open in each instance, and opened without one (from
  // the list, the breadcrumb or launch) goes back to it, before painting so
  // another thread never flashes up first
  useEffect(() => {
    if (instanceId && threadId && threadId !== NEW_SESSION)
      rememberDevboxThread(instanceId, threadId)
  }, [instanceId, threadId])
  useLayoutEffect(() => {
    if (threadId) return
    const last = lastDevboxThread(instanceId)
    if (last)
      setParams(
        (prev) => {
          const next = new URLSearchParams(prev)
          next.set(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM, last)
          return next
        },
        { replace: true }
      )
  }, [instanceId, threadId, setParams])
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
          url: getWorkbenchDevboxesAbsPath(workbenchId),
        },
        ...(instanceName
          ? [
              {
                label: (
                  <DevboxInstanceCrumb
                    workbenchId={workbenchId}
                    instanceId={instanceId}
                  />
                ),
                textValue: instanceName,
              },
            ]
          : []),
      ],
      [workbench, workbenchId, instanceId, instanceName]
    )
  )
  const { tab, panelFile } = useDevboxPanel()
  // the trees open what's picked in the main view, so they take the usual side panel width
  useSidePanelWidth(
    // a file opened in the panel reads better wide too
    WIDE_PANEL_TABS.has(tab) || (tab === 'files' && panelFile)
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

const PageSC = styled.div({
  display: 'flex',
  alignItems: 'stretch',
  height: '100%',
  minHeight: 0,
  minWidth: 0,
})
