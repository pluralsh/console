import {
  CodeIcon,
  DashboardIcon,
  FolderIcon,
  ICON_FRAME_ICON_SIZE,
  ListBoxItem,
  ListIcon,
  RocketIcon,
  Select,
  TestTubeIcon,
  TicketIcon,
} from '@pluralsh/design-system'
import { navItemFill } from 'components/utils/sidebar/SidebarItem'
import { TRUNCATE } from 'components/utils/truncate'
import { useWorkbenchOptions } from 'components/workbenches/useWorkbenchOptions'
import {
  Delta,
  useWorkbenchJobCountsQuery,
  useWorkbenchQuery,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { ComponentProps, ReactNode, useMemo, useState } from 'react'
import { Link, matchPath, useLocation, useNavigate } from 'react-router-dom'
import {
  getWorkbenchAbsPath,
  WORKBENCH_ABS_PATH_MATCHER,
  WORKBENCH_DEVBOXES_REL_PATH,
  WORKBENCH_JOBS_REL_PATH,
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

// the size menu items use for their icons
const NAV_ICON_SIZE = ICON_FRAME_ICON_SIZE.small

type NavItem = {
  label: string
  icon: ReactNode
  // the first path segment under the workbench, '' for launch
  tab: string
  children?: { label: string; tab: string }[]
  badge?: ReactNode
}

// A workbench's pages, nested in the app sidebar under Workbenches while on
// one, with a selector to switch to another workbench.
export function WorkbenchSidebarNav({ workbenchId }: { workbenchId: string }) {
  const { pathname } = useLocation()
  const basePath = getWorkbenchAbsPath(workbenchId)
  const tab =
    matchPath(`${WORKBENCH_ABS_PATH_MATCHER}/:tab?/*`, pathname)?.params.tab ??
    ''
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
      badge: hasInProgressJobs && <InProgressDotSC aria-label="in progress" />,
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
      children: [
        { label: 'Issues', tab: WORKBENCHES_ISSUES_REL_PATH },
        { label: 'Alerts', tab: WORKBENCHES_ALERTS_REL_PATH },
      ],
    },
    { label: 'Evals', icon: <TestTubeIcon />, tab: WORKBENCHES_EVALS_REL_PATH },
  ]

  return (
    <NestedSC aria-label="Workbench">
      <WorkbenchSwitcher
        workbenchId={workbenchId}
        name={workbench?.name}
      />
      {items.map((item) => {
        const expanded = !!item.children?.some((c) => c.tab === tab)

        return (
          <div key={item.label}>
            <NavItemSC
              to={item.tab ? `${basePath}/${item.tab}` : basePath}
              $active={!item.children && tab === item.tab}
              aria-current={
                !item.children && tab === item.tab ? 'page' : undefined
              }
              aria-expanded={item.children ? expanded : undefined}
            >
              <IconSC>{item.icon}</IconSC>
              <LabelSC>{item.label}</LabelSC>
              {item.badge}
              {item.children && (
                <PlusMinusSC
                  $open={expanded}
                  aria-hidden
                />
              )}
            </NavItemSC>
            {expanded &&
              item.children?.map((child) => (
                <NavItemSC
                  key={child.tab}
                  to={`${basePath}/${child.tab}`}
                  $active={tab === child.tab}
                  aria-current={tab === child.tab ? 'page' : undefined}
                  $nested
                >
                  <LabelSC>{child.label}</LabelSC>
                </NavItemSC>
              ))}
          </div>
        )
      })}
    </NestedSC>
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
      ? [{ id: workbenchId, name }, ...workbenches]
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
      width={240}
      maxHeight={360}
      triggerButton={<SwitcherTrigger label={name ?? ''} />}
    >
      {options.map(({ id, name }) => (
        <ListBoxItem
          key={id}
          label={name}
          textValue={name}
        />
      ))}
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

// under the Workbenches item, its pages indented along a guide line from its
// icon, like a tree
const NestedSC = styled.nav(({ theme }) => ({
  alignSelf: 'stretch',
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
  // line up with the sidebar items, which bleed into the section's padding
  margin: `0 -${theme.spacing.xsmall} ${theme.spacing.xsmall}`,
  paddingLeft: theme.spacing.large,
  position: 'relative',
  '&::before': {
    borderLeft: theme.borders.hairline,
    bottom: theme.spacing.xxsmall,
    content: '""',
    left: theme.spacing.medium,
    position: 'absolute',
    top: theme.spacing.xxsmall,
  },
}))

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
    '&:focus-visible': { outline: theme.borders['outline-focused'] },
  }) as const

const NavItemSC = styled(Link)<{ $active: boolean; $nested?: boolean }>(
  ({ theme, $active, $nested }) => ({
    ...rowStyles(theme),
    background: $active ? navItemFill(theme, 'active') : 'transparent',
    color: $active ? theme.colors.text : theme.colors['text-light'],
    // nested rows line their labels up with their parent's
    ...($nested && {
      paddingLeft: `calc(${theme.spacing.small} + ${NAV_ICON_SIZE}px + ${theme.spacing.small})`,
    }),
    '&:hover': {
      background: $active ? undefined : navItemFill(theme, 'hover'),
      color: theme.colors.text,
    },
  })
)

const SwitcherTriggerSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...rowStyles(theme),
  color: theme.colors.text,
  cursor: 'pointer',
  justifyContent: 'space-between',
  marginBottom: theme.spacing.xxsmall,
  width: '100%',
  '&:hover': { background: navItemFill(theme, 'hover') },
}))

const IconSC = styled.span(({ theme }) => ({
  color: theme.colors['icon-light'],
  display: 'flex',
  flexShrink: 0,
  '& svg': { height: NAV_ICON_SIZE, width: NAV_ICON_SIZE },
}))

const LabelSC = styled.span({ ...TRUNCATE, flex: 1, minWidth: 0 })

// A + that folds into a − as its section opens: the vertical stroke turns flat
// onto the horizontal one, with the docs nav's springy easing
const PlusMinusSC = styled.span<{ $open: boolean }>(({ theme, $open }) => {
  const stroke = {
    backgroundColor: theme.colors['icon-xlight'],
    borderRadius: 1,
    content: '""',
    height: 1,
    left: 0,
    position: 'absolute',
    top: 'calc(50% - 0.5px)',
    transition: 'transform 0.175s cubic-bezier(.31,1.49,.64,1)',
    width: '100%',
  } as const

  return {
    flexShrink: 0,
    height: 10,
    position: 'relative',
    width: 10,
    '&::before': stroke,
    '&::after': { ...stroke, transform: `rotate(${$open ? 0 : 90}deg)` },
    '@media (prefers-reduced-motion: reduce)': {
      '&::after': { transition: 'none' },
    },
  }
})

const InProgressDotSC = styled.span(({ theme }) => ({
  backgroundColor: theme.colors['icon-info'],
  borderRadius: '50%',
  flexShrink: 0,
  height: 6,
  width: 6,
}))
