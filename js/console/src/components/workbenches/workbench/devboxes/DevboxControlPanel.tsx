import {
  Button,
  TerminalPromptIcon,
  CloseIcon,
  DocumentIcon,
  EmptyState,
  MonitorIcon,
  GitCompareIcon,
  FolderIcon,
  GaugeIcon,
  IconFrame,
  PrIcon,
  Tooltip,
} from '@pluralsh/design-system'
import { PrStatusIcon } from 'components/workbenches/common/WorkbenchJobPrIcon'
import {
  PanelHeaderSC,
  SidePanelContent,
} from 'components/ai/chatbot/SidePanelShared'
import { PanelRail } from 'components/layout/PanelRail'
import {
  SidePanel,
  useTopLevelSidePanel,
} from 'components/layout/TopLevelSidePanelState'
import {
  DevboxInstanceFragment,
  DevboxPullRequestFragment,
  useDevboxInstanceQuery,
} from 'generated/graphql'
import {
  ReactElement,
  ReactNode,
  useCallback,
  useEffect,
  useLayoutEffect,
  useRef,
  useState,
} from 'react'
import { matchPath, useLocation, useSearchParams } from 'react-router-dom'
import {
  WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_INSTANCE_ABS_PATH,
  WORKBENCH_DEVBOX_FILE_QUERY_PARAM,
  WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_INSTANCE_PARAM_ID,
  WORKBENCH_DEVBOX_PR_QUERY_PARAM,
  WORKBENCH_DEVBOX_TAB_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
  WORKBENCH_DEVBOX_VIEW_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { DevboxBrowserView } from './DevboxBrowserTab'
import { useDevboxChangeStat } from './devboxChanges'
import { DevboxDiffStat, diffStatLabel } from './DevboxDiffStat'
import { DevboxDiffTab } from './DevboxDiffTab'
import { DevboxFilesTab } from './DevboxFilesTab'
import { DevboxFileViewer } from './DevboxFileViewer'
import { isInstanceLive } from './devboxIdle'
import { pullRequestsStatus, useDevboxPullRequests } from './devboxPullRequests'
import { DevboxPlansTab } from './DevboxPlansTab'
import { useDevboxThreadPlans } from './useDevboxThreadPlans'
import { DevboxPullRequestsTab } from './DevboxPullRequestsTab'
import { DevboxTerminalTab } from './DevboxTerminalTab'
import { selectedThread } from './devboxThreads'
import { DevboxUsageTab } from './DevboxUsageTab'
import { useDevboxWorkspaceApi } from './devboxWorkspaceApi'
import { addToPrompt } from './devboxPromptInserts'

const SIDE_PANEL_TYPE: SidePanel = 'devbox'
const OPEN_KEY = 'plural-devbox-panel-open'

export type DevboxPanelTab =
  | 'files'
  | 'plans'
  | 'changes'
  | 'prs'
  | 'terminal'
  | 'browser'
  | 'usage'

const PANEL_TABS: {
  key: DevboxPanelTab
  label: string
  icon: ReactElement
}[] = [
  { key: 'files', label: 'Files', icon: <FolderIcon size={14} /> },
  { key: 'plans', label: 'Plans', icon: <DocumentIcon size={14} /> },
  { key: 'changes', label: 'Changes', icon: <GitCompareIcon size={14} /> },
  { key: 'prs', label: 'Pull requests', icon: <PrIcon size={14} /> },
  {
    key: 'terminal',
    label: 'Terminal',
    icon: <TerminalPromptIcon size={14} />,
  },
  { key: 'browser', label: 'Browser', icon: <MonitorIcon size={14} /> },
  { key: 'usage', label: 'Usage', icon: <GaugeIcon size={14} /> },
]

export const isPanelTab = (tab: Nullable<string>): tab is DevboxPanelTab =>
  PANEL_TABS.some((t) => t.key === tab)

// the browser tab is only for boxes that run one, the plans tab for threads with plans
// and a tab the instance's api can't serve is hidden rather than shown empty
function usePanelTabs(
  instanceId: Nullable<string>,
  instance: Nullable<DevboxInstanceFragment>,
  hasPlans: boolean
) {
  const api = useDevboxWorkspaceApi(instanceId || null)
  return PANEL_TABS.filter((t) => {
    if (t.key === 'files') return !!api.listFiles
    // plans open through the file api, and the tab is only there once the thread has one
    if (t.key === 'plans') return hasPlans && !!api.readFile
    if (t.key === 'terminal') return !!api.openStream
    if (t.key === 'browser')
      return !!instance?.devbox?.browser && !!api.openStream
    return true
  })
}

const readOpen = () => localStorage.getItem(OPEN_KEY) !== 'false'

// the pull requests tab wears the state its pull requests are in, like their rows do
function prTabIcon(
  prs: Pick<DevboxPullRequestFragment, 'status'>[],
  fallback: ReactNode
) {
  const status = pullRequestsStatus(prs)
  return status ? (
    <PrStatusIcon
      status={status}
      size={14}
    />
  ) : (
    fallback
  )
}

// the panel lives in the app's top-level side panel, beside the header, and
// remembers whether it was left open across instances
export function useDevboxPanel() {
  const { sidePanel, setSidePanel, closeSidePanel } = useTopLevelSidePanel()
  const [params, setParams] = useSearchParams()
  const tabParam = params.get(WORKBENCH_DEVBOX_TAB_QUERY_PARAM)

  const setOpen = useCallback(
    (open: boolean) => {
      localStorage.setItem(OPEN_KEY, `${open}`)
      if (open) setSidePanel(SIDE_PANEL_TYPE)
      else closeSidePanel(SIDE_PANEL_TYPE)
    },
    [setSidePanel, closeSidePanel]
  )
  const update = (changes: Record<string, Nullable<string>>) =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev)
        // an image preview gives way to whatever is opened next
        next.delete(WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM)
        for (const [key, value] of Object.entries(changes))
          if (value) next.set(key, value)
          else next.delete(key)
        return next
      },
      { replace: true }
    )
  const setTab = (tab: DevboxPanelTab) =>
    update({
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: tab === 'files' ? null : tab,
      [WORKBENCH_DEVBOX_PR_QUERY_PARAM]: null,
    })
  // opens the pull requests tab on one pr, which stays highlighted until the tab changes
  const showPullRequest = (url: string) => {
    update({
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: 'prs',
      [WORKBENCH_DEVBOX_PR_QUERY_PARAM]: url,
    })
    setOpen(true)
  }
  // the main view shows at most one of the browser, an open file, or a change's diff
  const selectFile = (path: Nullable<string>) =>
    update({
      [WORKBENCH_DEVBOX_FILE_QUERY_PARAM]: path,
      [WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_VIEW_QUERY_PARAM]: null,
    })
  const selectChange = (change: Nullable<string>) =>
    update({
      [WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM]: change,
      [WORKBENCH_DEVBOX_FILE_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_VIEW_QUERY_PARAM]: null,
    })
  // a trailing `/` only reveals a directory in the tree, a file also replaces
  // the instance's main view with the file
  const openFile = (path: string) => {
    update({
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_FILE_QUERY_PARAM]: path,
      [WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_VIEW_QUERY_PARAM]: null,
    })
    setOpen(true)
  }
  // an image previews over the files tab, leaving the main view as it was
  const showImage = (path: string) => {
    update({
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_PR_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM]: path,
    })
    setOpen(true)
  }
  const closeImage = () => update({})
  // a plan opens in the main view with the plans tab beside it
  const showPlan = (path: string) => {
    update({
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: 'plans',
      [WORKBENCH_DEVBOX_FILE_QUERY_PARAM]: path,
      [WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_VIEW_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_PR_QUERY_PARAM]: null,
    })
    setOpen(true)
  }
  // the browser shows in one place at a time, so moving it to the main view
  // takes it out of the panel
  const browserToMain = () =>
    update({
      [WORKBENCH_DEVBOX_VIEW_QUERY_PARAM]: 'browser',
      [WORKBENCH_DEVBOX_FILE_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: null,
    })
  const browserToPanel = () => {
    update({
      [WORKBENCH_DEVBOX_VIEW_QUERY_PARAM]: null,
      [WORKBENCH_DEVBOX_TAB_QUERY_PARAM]: 'browser',
      [WORKBENCH_DEVBOX_PR_QUERY_PARAM]: null,
    })
    setOpen(true)
  }

  const file = params.get(WORKBENCH_DEVBOX_FILE_QUERY_PARAM)
  const change = params.get(WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM)
  const browserInMain =
    params.get(WORKBENCH_DEVBOX_VIEW_QUERY_PARAM) === 'browser'

  return {
    isOpen: sidePanel === SIDE_PANEL_TYPE,
    setOpen,
    tab: isPanelTab(tabParam) ? tabParam : 'files',
    setTab,
    highlightedPr: params.get(WORKBENCH_DEVBOX_PR_QUERY_PARAM),
    threadId: params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM),
    showPullRequest,
    file,
    viewedFile: file && !file.endsWith('/') ? file : null,
    selectFile,
    openFile,
    image: params.get(WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM),
    showImage,
    closeImage,
    showPlan,
    change,
    selectChange,
    browserInMain,
    browserToMain,
    browserToPanel,
  }
}

// opens the panel on the instance page if it was left open, closing it on leave
// waits for the instance: one that failed to load or doesn't exist gets no
// panel, since every tab in it would be empty
export function useDevboxPanelAutoOpen(instanceId: string, loaded: boolean) {
  const { setSidePanel, closeSidePanel } = useTopLevelSidePanel()
  useEffect(() => {
    if (!loaded) return
    if (readOpen()) setSidePanel(SIDE_PANEL_TYPE)
    return () => closeSidePanel(SIDE_PANEL_TYPE)
  }, [instanceId, loaded, setSidePanel, closeSidePanel])
}

export function DevboxPanelRail({
  instance,
}: {
  instance: DevboxInstanceFragment
}) {
  const { isOpen, setOpen, setTab, browserInMain, browserToPanel, threadId } =
    useDevboxPanel()
  const plans = useDevboxThreadPlans(
    instance.id,
    selectedThread(instance.threads, threadId),
    instance.threads,
    isInstanceLive(instance.status)
  )
  const changes = useDevboxChangeStat(
    isOpen ? null : instance.id,
    isInstanceLive(instance.status)
  )
  const { pullRequests, open } = useDevboxPullRequests(instance.id)
  const tabs = usePanelTabs(instance.id, instance, plans.length > 0)
  if (isOpen) return null
  return (
    <PanelRail
      tabs={tabs.map((t) => {
        if (t.key === 'changes' && changes.files)
          return {
            ...t,
            label: `${t.label}: ${diffStatLabel(changes)}`,
            showDot: true,
          }
        if (t.key === 'plans') return { ...t, count: plans.length }
        if (t.key === 'prs')
          return {
            ...t,
            label: open.length ? `${t.label}: ${open.length} open` : t.label,
            icon: prTabIcon(pullRequests, t.icon),
          }
        return t
      })}
      onOpen={(tab) => {
        if (tab === 'browser' && browserInMain) return browserToPanel()
        setTab(tab)
        setOpen(true)
      }}
    />
  )
}

export function DevboxPanelContent() {
  // the panel renders outside the instance's route, so useParams can't see it
  const { pathname } = useLocation()
  const instanceId =
    matchPath(WORKBENCH_DEVBOX_INSTANCE_ABS_PATH, pathname)?.params[
      WORKBENCH_DEVBOX_INSTANCE_PARAM_ID
    ] ?? ''
  const { data } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const instance = data?.devboxInstance
  const api = useDevboxWorkspaceApi(instanceId || null)
  const live = isInstanceLive(instance?.status)
  const {
    setOpen,
    tab,
    setTab,
    highlightedPr,
    threadId,
    file: filePath,
    selectFile,
    image,
    closeImage,
    showPlan,
    change,
    selectChange,
    browserInMain,
    browserToMain,
    browserToPanel,
  } = useDevboxPanel()

  const [headerActions, setHeaderActions] =
    useState<Nullable<HTMLDivElement>>(null)

  const changes = useDevboxChangeStat(instanceId || null, live)
  const { pullRequests } = useDevboxPullRequests(instanceId || null)
  const plans = useDevboxThreadPlans(
    instanceId,
    selectedThread(instance?.threads, threadId),
    instance?.threads,
    live
  )
  const tabs = usePanelTabs(instanceId, instance, plans.length > 0)
  const { headerRef, labelledRef, labelled } = useTabLabelsFit()
  // with the browser in the main view the panel keeps to its other tabs, and
  // the browser tab moves it back
  const active =
    tabs.find(
      (t) => t.key === tab && !(t.key === 'browser' && browserInMain)
    ) ?? tabs[0]
  // once opened, the terminal stays mounted (hidden) across tab switches: each
  // remount reconnects every session through console, KAS and the box's router
  const [terminalFor, setTerminalFor] = useState<Nullable<string>>(null)
  if (active?.key === 'terminal' && instanceId && terminalFor !== instanceId)
    setTerminalFor(instanceId)
  const terminalMounted = !!instanceId && terminalFor === instanceId

  return (
    <SidePanelContent>
      <PanelHeaderSC
        ref={headerRef}
        css={{ position: 'relative' }}
      >
        {/* the labelled tabs' width, measured whether or not they're shown */}
        <MeasureSC
          ref={labelledRef}
          aria-hidden
          inert
        >
          {tabs.map((t) => (
            <TabSC
              key={t.key}
              as="span"
              $selected={false}
              $padded
            >
              {t.icon}
              <span>{t.label}</span>
              {t.key === 'changes' && <DevboxDiffStat stat={changes} />}
            </TabSC>
          ))}
        </MeasureSC>
        <TabStripSC
          role="tablist"
          $labelled={labelled}
        >
          {tabs.map((t) => {
            const selected = t.key === active.key
            const movesBrowser = t.key === 'browser' && browserInMain
            const button = (
              <TabSC
                key={t.key}
                type="button"
                role="tab"
                aria-selected={selected}
                aria-label={t.label}
                $selected={selected}
                $padded={labelled || (t.key === 'changes' && !!changes.files)}
                onClick={() =>
                  movesBrowser ? browserToPanel() : setTab(t.key)
                }
              >
                {t.key === 'prs' ? prTabIcon(pullRequests, t.icon) : t.icon}
                {labelled && <span>{t.label}</span>}
                {t.key === 'changes' && <DevboxDiffStat stat={changes} />}
              </TabSC>
            )
            return labelled && !movesBrowser ? (
              button
            ) : (
              <Tooltip
                key={t.key}
                label={movesBrowser ? 'Move the browser here' : t.label}
                placement="bottom"
              >
                {button}
              </Tooltip>
            )
          })}
        </TabStripSC>
        <HeaderActionsSC ref={setHeaderActions} />
        <IconFrame
          clickable
          css={{ flexShrink: 0 }}
          icon={<CloseIcon />}
          onClick={() => setOpen(false)}
          tooltip="Close panel"
        />
      </PanelHeaderSC>
      {instance && (
        <PanelBodySC
          $flush={
            active.key === 'changes' ||
            active.key === 'files' ||
            active.key === 'plans' ||
            active.key === 'terminal' ||
            active.key === 'browser'
          }
        >
          {active.key === 'files' && live && image && (
            <DevboxFileViewer
              key={image}
              api={api}
              path={image}
              onClose={closeImage}
            />
          )}
          {active.key === 'files' && !(live && image) && (
            <DevboxFilesTab
              instanceId={instanceId}
              api={api}
              live={live}
              selected={filePath}
              onSelect={selectFile}
            />
          )}
          {active.key === 'plans' && (
            <DevboxPlansTab
              plans={plans}
              selected={filePath}
              onSelect={showPlan}
            />
          )}
          {active.key === 'changes' && (
            <DevboxDiffTab
              instanceId={instanceId}
              live={live}
              selected={change}
              onSelect={selectChange}
              headerActions={headerActions}
            />
          )}
          {active.key === 'prs' && (
            <DevboxPullRequestsTab
              instance={instance}
              live={live}
              highlighted={highlightedPr}
            />
          )}
          {(active.key === 'terminal' || terminalMounted) && (
            <DevboxTerminalTab
              key={instanceId}
              instanceId={instanceId}
              api={api}
              live={live}
              headerActions={headerActions}
              visible={active.key === 'terminal'}
            />
          )}
          {active.key === 'usage' && (
            <DevboxUsageTab
              instance={instance}
              thread={selectedThread(instance.threads, threadId)}
            />
          )}
          {active.key === 'browser' &&
            (browserInMain ? (
              <EmptyState
                message="The browser is in the main view"
                description="Move it back here to keep it beside the session."
              >
                <Button
                  small
                  secondary
                  onClick={browserToPanel}
                >
                  Move to sidebar
                </Button>
              </EmptyState>
            ) : (
              <DevboxBrowserView
                instanceId={instanceId}
                api={api}
                live={live}
                placement="panel"
                onMove={browserToMain}
                onPick={(element) =>
                  instanceId && addToPrompt(instanceId, element)
                }
              />
            ))}
        </PanelBodySC>
      )}
    </SidePanelContent>
  )
}

// room kept for the close button and a tab's own header actions, so the labels
// don't come and go as the actions change with the tab
const HEADER_ACTIONS_RESERVE = 96

// labels show on every tab when they all fit and on none when they don't, so
// picking a tab never moves the others
function useTabLabelsFit() {
  const headerRef = useRef<HTMLDivElement>(null)
  const labelledRef = useRef<HTMLDivElement>(null)
  const [labelled, setLabelled] = useState(false)
  useLayoutEffect(() => {
    const header = headerRef.current
    const tabs = labelledRef.current
    if (!header || !tabs) return
    const measure = () =>
      setLabelled(
        tabs.offsetWidth + HEADER_ACTIONS_RESERVE <= header.clientWidth
      )
    measure()
    const observer = new ResizeObserver(measure)
    observer.observe(header)
    observer.observe(tabs)
    return () => observer.disconnect()
  }, [])
  return { headerRef, labelledRef, labelled }
}

const MeasureSC = styled.div(({ theme }) => ({
  position: 'absolute',
  top: 0,
  left: 0,
  display: 'flex',
  gap: theme.spacing.xxsmall,
  width: 'max-content',
  height: 0,
  overflow: 'hidden',
  visibility: 'hidden',
}))

const TabStripSC = styled.div<{ $labelled: boolean }>(
  ({ theme, $labelled }) => ({
    display: 'flex',
    alignItems: 'center',
    // labelled tabs bring their own padding
    gap: $labelled ? theme.spacing.xxsmall : theme.spacing.small,
    flex: 1,
    minWidth: 0,
    overflowX: 'auto',
  })
)

// matches the job panel's sub-tabs
const TabSC = styled.button<{
  $selected: boolean
  $padded: boolean
}>(({ theme, $selected, $padded }) => {
  const selectedFill =
    theme.mode === 'light'
      ? theme.colors.grey[50]
      : theme.colors['fill-one-selected']
  return {
    ...theme.partials.reset.button,
    ...theme.partials.text.caption,
    display: 'inline-flex',
    alignItems: 'center',
    gap: theme.spacing.xsmall,
    flexShrink: 0,
    height: 28,
    minWidth: 28,
    justifyContent: 'center',
    padding: `0 ${$padded ? theme.spacing.xsmall : 0}`,
    borderRadius: theme.borderRadiuses.medium,
    cursor: 'pointer',
    color: $selected ? theme.colors.text : theme.colors['icon-light'],
    backgroundColor: $selected ? selectedFill : 'transparent',
    boxShadow: $selected
      ? `inset 0 0 0 ${theme.borderWidths.default}px ${theme.colors.border}`
      : 'none',
    '&:hover': {
      backgroundColor: $selected
        ? selectedFill
        : theme.colors['fill-zero-hover'],
    },
    '&:focus-visible': { outline: theme.borders['outline-focused'] },
  }
})

const HeaderActionsSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flexShrink: 0,
  '&:empty': { display: 'none' },
}))

const PanelBodySC = styled.div<{ $flush: boolean }>(({ theme, $flush }) => ({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  overflow: 'auto',
  padding: $flush ? 0 : theme.spacing.medium,
}))
