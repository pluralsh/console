import {
  CodeIcon,
  DashboardIcon,
  FolderIcon,
  ListIcon,
  RocketIcon,
  TestTubeIcon,
  TicketIcon,
} from '@pluralsh/design-system'
import { SidebarContext } from 'components/layout/Sidebar'
import { runtimeToIcon } from 'components/settings/ai/agent-runtimes/AIAgentRuntimeIcon'
import {
  SIDEBAR_ICON_SIZE,
  SIDEBAR_ITEM_SIZE,
  SidebarItem,
} from 'components/utils/sidebar/SidebarItem'
import {
  AgentRuntimeType,
  Delta,
  useWorkbenchJobCountsQuery,
  useWorkbenchQuery,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { ReactNode, use, useMemo } from 'react'
import { matchPath, useLocation } from 'react-router-dom'
import {
  getWorkbenchAbsPath,
  WORKBENCH_ABS_PATH_MATCHER,
  WORKBENCH_DEVBOXES_REL_PATH,
  WORKBENCH_JOBS_REL_PATH,
  WORKBENCH_PARAM_ID,
  WORKBENCHES_ALERTS_REL_PATH,
  WORKBENCHES_EVALS_REL_PATH,
  WORKBENCHES_FILES_REL_PATH,
  WORKBENCHES_ISSUES_REL_PATH,
  WORKBENCHES_MONITORING_REL_PATH,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from './job/usePollWhileRunning'
import { isJobRunning } from './job/WorkbenchJobActivity'
import { useWorkbenchJobDeltaListener } from './useWorkbenchJobsDelta'

type NavItem = {
  label: string
  icon: ReactNode
  // the first path segment under the workbench, '' for launch
  tab: string
  // other tabs it's the item for, e.g. work items' alerts beside its issues
  alsoTabs?: string[]
  badge?: boolean
}

// The workbench being worked with, and its pages nested under it: the
// sidebar's items under Workbenches in workbench mode.
export function WorkbenchSidebarNav({ workbenchId }: { workbenchId: string }) {
  const { isExpanded } = use(SidebarContext)
  const { pathname } = useLocation()
  const basePath = getWorkbenchAbsPath(workbenchId)
  // the current page's tab, if it's one of this workbench's
  const match = matchPath(`${WORKBENCH_ABS_PATH_MATCHER}/:tab?/*`, pathname)
  const tab =
    match?.params[WORKBENCH_PARAM_ID] === workbenchId
      ? (match.params.tab ?? '')
      : null
  // shares the workbench page's query
  const { data } = useWorkbenchQuery({
    variables: { id: workbenchId },
    fetchPolicy: 'cache-first',
  })
  const workbench = data?.workbench
  const hasInProgressJobs = useWorkbenchHasInProgressJobs(workbenchId)

  const items: NavItem[] = [
    { label: 'Launch', icon: <RocketIcon />, tab: '' },
    { label: 'Devboxes', icon: <CodeIcon />, tab: WORKBENCH_DEVBOXES_REL_PATH },
    {
      label: 'Jobs',
      icon: <ListIcon />,
      tab: WORKBENCH_JOBS_REL_PATH,
      badge: hasInProgressJobs,
    },
    {
      label: 'Monitoring',
      icon: <DashboardIcon />,
      tab: WORKBENCHES_MONITORING_REL_PATH,
    },
    ...(workbench?.filesystemEnabled
      ? [
          {
            label: 'Files',
            icon: <FolderIcon />,
            tab: WORKBENCHES_FILES_REL_PATH,
          },
        ]
      : []),
    {
      label: 'Work items',
      icon: <TicketIcon />,
      tab: WORKBENCHES_ISSUES_REL_PATH,
      alsoTabs: [WORKBENCHES_ALERTS_REL_PATH],
    },
    { label: 'Evals', icon: <TestTubeIcon />, tab: WORKBENCHES_EVALS_REL_PATH },
  ]

  const isItemActive = (item: NavItem) =>
    tab != null && (tab === item.tab || !!item.alsoTabs?.includes(tab))
  // the workbench's own row is current on its pages that aren't one of these
  // (e.g. its settings)
  const workbenchActive = tab != null && !items.some(isItemActive)
  const name = workbench?.name ?? 'Workbench'
  const RuntimeIcon =
    runtimeToIcon[workbench?.agentRuntime?.type ?? AgentRuntimeType.Custom]

  return (
    <WorkbenchGroupSC
      role="group"
      aria-label={`Workbench ${name}`}
      $isExpanded={isExpanded}
    >
      <SidebarItem
        asLink
        to={basePath}
        active={workbenchActive}
        aria-current={workbenchActive ? 'page' : undefined}
        expandedLabel={name}
        tooltip={name}
        className="workbench-sidebar-heading"
      >
        <IconSC>
          <RuntimeIcon
            fullColor
            size={14}
          />
        </IconSC>
      </SidebarItem>
      <WorkbenchPagesSC $isExpanded={isExpanded}>
        {items.map((item) => {
          const active = isItemActive(item)

          return (
            <SidebarItem
              key={item.label}
              asLink
              to={item.tab ? `${basePath}/${item.tab}` : basePath}
              active={active}
              aria-current={active ? 'page' : undefined}
              expandedLabel={item.label}
              tooltip={item.label}
            >
              <IconSC>
                {item.icon}
                {item.badge && <InProgressDotSC aria-label="in progress" />}
              </IconSC>
            </SidebarItem>
          )
        })}
      </WorkbenchPagesSC>
    </WorkbenchGroupSC>
  )
}

// how far the workbench sits in from Workbenches, its parent
const WORKBENCH_INDENT = '0.75rem'

// Expanded, the workbench is indented under Workbenches and its pages further
// under it, along a guide line from its icon. Collapsed, where there's no room
// to indent, a hairline box holds the workbench and its pages together.
const WorkbenchGroupSC = styled.div<{ $isExpanded: boolean }>(
  ({ theme, $isExpanded }) => ({
    display: 'flex',
    flexDirection: 'column',
    flexShrink: 0,
    gap: theme.spacing.xxxsmall,
    ...($isExpanded
      ? { alignSelf: 'stretch', marginLeft: WORKBENCH_INDENT }
      : {
          alignSelf: 'center',
          alignItems: 'center',
          border: theme.borders.hairline,
          borderRadius: theme.borderRadiuses.large,
          padding: theme.spacing.xxxsmall,
        }),
    '.workbench-sidebar-heading': {
      color: theme.colors.text,
      fontWeight: 600,
    },
  })
)

const WorkbenchPagesSC = styled.div<{ $isExpanded: boolean }>(
  ({ theme, $isExpanded }) => ({
    display: 'flex',
    flexDirection: 'column',
    gap: theme.spacing.xxxsmall,
    ...($isExpanded
      ? {
          // the guide line runs down from the middle of the workbench's icon
          borderLeft: theme.borders.hairline,
          marginLeft: `calc(${theme.spacing.small} + ${SIDEBAR_ICON_SIZE} / 2)`,
          paddingLeft: theme.spacing.xxsmall,
        }
      : { alignItems: 'center', width: SIDEBAR_ITEM_SIZE }),
  })
)

// reads the status counts rather than a page of jobs, so this poll never
// overwrites the paginated jobs list in the cache
export function useWorkbenchHasInProgressJobs(workbenchId: string) {
  const { data, refetch } = useWorkbenchJobCountsQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    pollInterval: WORKBENCH_JOB_FALLBACK_POLL_INTERVAL,
    fetchPolicy: 'cache-and-network',
  })

  // only a new job or one that stopped running changes whether any are in progress
  useWorkbenchJobDeltaListener(workbenchId, (delta, job) => {
    if (delta === Delta.Create || !isJobRunning(job.status)) refetch()
  })

  return useMemo(
    () =>
      (data?.workbench?.runCounts?.statuses ?? []).some(
        (entry) =>
          !!entry?.count &&
          (entry.status === WorkbenchJobStatus.Pending ||
            entry.status === WorkbenchJobStatus.Running)
      ),
    [data]
  )
}

// the in-progress dot sits on the icon's corner, so it shows collapsed too
const IconSC = styled.span({
  display: 'flex',
  flexShrink: 0,
  position: 'relative',
})

const InProgressDotSC = styled.span(({ theme }) => ({
  backgroundColor: theme.colors['icon-info'],
  borderRadius: '50%',
  boxShadow: `0 0 0 0.125rem ${theme.colors['fill-accent']}`,
  height: '0.375rem',
  position: 'absolute',
  right: '-0.125rem',
  top: '-0.125rem',
  width: '0.375rem',
}))
