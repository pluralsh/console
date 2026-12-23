import {
  CodeIcon,
  DashboardIcon,
  FolderIcon,
  ListIcon,
  RocketIcon,
  Select,
  TestTubeIcon,
  TicketIcon,
} from '@pluralsh/design-system'
import { SidebarContext } from 'components/layout/Sidebar'
import { navItemFill, SidebarItem } from 'components/utils/sidebar/SidebarItem'
import { TRUNCATE } from 'components/utils/truncate'
import { useWorkbenchOptions } from 'components/workbenches/useWorkbenchOptions'
import {
  WORKBENCH_OPTION_WIDTH,
  workbenchOptionItem,
} from 'components/workbenches/common/WorkbenchOptionItem'
import {
  Delta,
  useWorkbenchJobCountsQuery,
  useWorkbenchQuery,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { ComponentProps, ReactNode, use, useMemo, useState } from 'react'
import { matchPath, useLocation, useNavigate } from 'react-router-dom'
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
import styled, { DefaultTheme } from 'styled-components'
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

// A workbench's pages, the sidebar's items in workbench mode, under a selector
// to switch to another workbench.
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

  return (
    <>
      {isExpanded && (
        <WorkbenchSwitcher
          workbenchId={workbenchId}
          name={workbench?.name}
        />
      )}
      {items.map((item) => {
        const active =
          tab != null && (tab === item.tab || !!item.alsoTabs?.includes(tab))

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
    </>
  )
}

// switches to another workbench, like the breadcrumb's selector
function WorkbenchSwitcher({
  workbenchId,
  name,
}: {
  workbenchId: string
  name: Nullable<string>
}) {
  const navigate = useNavigate()
  const [isOpen, setIsOpen] = useState(false)
  const { workbenches } = useWorkbenchOptions()
  const options = workbenches.some(({ id }) => id === workbenchId)
    ? workbenches
    : name
      ? [
          { id: workbenchId, name, description: null, tools: null },
          ...workbenches,
        ]
      : workbenches

  return (
    <Select
      label="Workbench"
      isOpen={isOpen}
      onOpenChange={setIsOpen}
      selectedKey={workbenchId}
      onSelectionChange={(key) => {
        if (key && `${key}` !== workbenchId)
          navigate(getWorkbenchAbsPath(`${key}`))
      }}
      placement="left"
      width={WORKBENCH_OPTION_WIDTH}
      maxHeight={360}
      triggerButton={<SwitcherTrigger label={name ?? ''} />}
    >
      {options.map(workbenchOptionItem)}
    </Select>
  )
}

function SwitcherTrigger({
  label,
  isOpen: _isOpen,
  ...props
}: { label: string; isOpen?: boolean } & ComponentProps<'button'>) {
  return (
    <SwitcherTriggerSC
      type="button"
      aria-label={`Workbench: ${label}`}
      {...props}
    >
      <LabelSC>{label}</LabelSC>
      <svg
        width="10"
        height="10"
        viewBox="0 0 10 10"
        fill="none"
        aria-hidden
        css={{ flexShrink: 0 }}
      >
        <path
          d="M2.5 3.75 5 1.25l2.5 2.5M2.5 6.25 5 8.75l2.5-2.5"
          stroke="currentColor"
          strokeLinecap="round"
          strokeLinejoin="round"
        />
      </svg>
    </SwitcherTriggerSC>
  )
}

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

const rowStyles = (theme: DefaultTheme) =>
  ({
    ...theme.partials.text.body2,
    alignItems: 'center',
    borderRadius: theme.borderRadiuses.medium,
    display: 'flex',
    flexShrink: 0,
    gap: theme.spacing.small,
    height: 32,
    minWidth: 0,
    padding: `0 ${theme.spacing.small}`,
    textDecoration: 'none',
    // inset: the sidebar clips anything past its edge
    '&:focus-visible': {
      outline: theme.borders['outline-focused'],
      outlineOffset: -1,
    },
  }) as const

const SwitcherTriggerSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...rowStyles(theme),
  color: theme.colors.text,
  alignSelf: 'stretch',
  cursor: 'pointer',
  height: 40,
  justifyContent: 'space-between',
  // stretched across the section like the items below it
  margin: `${theme.spacing.xsmall} -${theme.spacing.xsmall} 0`,
  width: 'auto',
  '&:hover': { background: navItemFill(theme, 'hover') },
}))

// the in-progress dot sits on the icon's corner, so it shows collapsed too
const IconSC = styled.span({
  display: 'flex',
  flexShrink: 0,
  position: 'relative',
})

const LabelSC = styled.span({ ...TRUNCATE, flex: 1, minWidth: 0 })

const InProgressDotSC = styled.span(({ theme }) => ({
  backgroundColor: theme.colors['icon-info'],
  borderRadius: '50%',
  boxShadow: `0 0 0 2px ${theme.colors['fill-accent']}`,
  height: 6,
  position: 'absolute',
  right: -2,
  top: -2,
  width: 6,
}))
