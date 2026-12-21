import {
  CodeIcon,
  DashboardIcon,
  FolderIcon,
  ICON_FRAME_ICON_SIZE,
  ListIcon,
  MenuCollapseIcon,
  MenuOpenIcon,
  RocketIcon,
  TestTubeIcon,
  TicketIcon,
  Tooltip,
  WrapWithIf,
} from '@pluralsh/design-system'
import { ReactNode, useState } from 'react'
import { Link } from 'react-router-dom'
import {
  WORKBENCH_DEVBOXES_REL_PATH,
  WORKBENCH_JOBS_REL_PATH,
  WORKBENCHES_ALERTS_REL_PATH,
  WORKBENCHES_EVALS_REL_PATH,
  WORKBENCHES_FILES_REL_PATH,
  WORKBENCHES_ISSUES_REL_PATH,
  WORKBENCHES_MONITORING_REL_PATH,
} from 'routes/workbenchesRoutesConsts'
import usePersistedState from 'components/hooks/usePersistedState'
import styled from 'styled-components'
import { navItemFill, WorkbenchNavJobs } from './WorkbenchNavJobs'

export const WORKBENCH_NAV_WIDTH = 240
// a 32px icon button, the items' padding on both sides and the nav's border
const WORKBENCH_NAV_COLLAPSED_WIDTH = 49
// the size menu items use for their icons
const NAV_ICON_SIZE = ICON_FRAME_ICON_SIZE.small

// pages with wide content of their own
const COLLAPSING_TABS = new Set([
  WORKBENCH_JOBS_REL_PATH,
  WORKBENCHES_MONITORING_REL_PATH,
  WORKBENCHES_FILES_REL_PATH,
])

type NavItem = {
  label: string
  icon: ReactNode
  // the first path segment under the workbench, '' for launch
  tab: string
  children?: { label: string; tab: string }[]
  badge?: ReactNode
}

// The workbench's left nav: its pages on top, and a small status grouped list
// of recent jobs below.
export function WorkbenchNav({
  workbenchId,
  basePath,
  tab,
  filesEnabled,
  hasInProgressJobs,
}: {
  workbenchId: string
  basePath: string
  tab: string
  filesEnabled: boolean
  hasInProgressJobs: boolean
}) {
  // collapsed to its icons, e.g. to give a page like monitoring the room
  const [collapsed, setCollapsed] = usePersistedState(
    'workbench-nav-collapsed',
    false
  )
  // Pages that want the room collapse the nav on arrival, however they're
  // reached (the nav, a link, back), and leaving them for another page brings
  // it back. Only a collapse the nav did itself is undone: one the user chose
  // stays, and expanding it by hand there sticks. Adjusted while rendering, so
  // the nav never paints in the wrong state first.
  const [seenTab, setSeenTab] = useState<string | null>(null)
  const [autoCollapsed, setAutoCollapsed] = useState(false)
  if (tab !== seenTab) {
    setSeenTab(tab)
    if (COLLAPSING_TABS.has(tab)) {
      if (!collapsed) {
        setCollapsed(true)
        setAutoCollapsed(true)
      }
    } else if (autoCollapsed) {
      setCollapsed(false)
      setAutoCollapsed(false)
    }
  }
  const toggle = () => {
    setAutoCollapsed(false)
    setCollapsed(!collapsed)
  }
  const items: NavItem[] = [
    { label: 'Launch', icon: <RocketIcon />, tab: '' },
    { label: 'Devboxes', icon: <CodeIcon />, tab: WORKBENCH_DEVBOXES_REL_PATH },
    {
      label: 'Jobs',
      icon: <ListIcon />,
      tab: WORKBENCH_JOBS_REL_PATH,
      badge: hasInProgressJobs && <InProgressDotSC className="in-progress" />,
    },
    {
      label: 'Monitoring',
      icon: <DashboardIcon />,
      tab: WORKBENCHES_MONITORING_REL_PATH,
    },
    ...(filesEnabled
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
    <NavSC $collapsed={collapsed}>
      <ItemsSC>
        {items.map((item) => {
          const childActive = !!item.children?.some((c) => c.tab === tab)
          // collapsed, a parent stands in for its children
          const expanded = childActive && !collapsed
          const link = (
            <NavItemSC
              to={item.tab ? `${basePath}/${item.tab}` : basePath}
              $active={
                item.children ? childActive && collapsed : tab === item.tab
              }
              $collapsed={collapsed}
              aria-label={collapsed ? item.label : undefined}
              aria-expanded={item.children && !collapsed ? expanded : undefined}
            >
              <IconSC>{item.icon}</IconSC>
              {!collapsed && <span css={{ flex: 1 }}>{item.label}</span>}
              {item.badge}
              {item.children && !collapsed && (
                <PlusMinusSC
                  $open={expanded}
                  aria-hidden
                />
              )}
            </NavItemSC>
          )

          return (
            <div key={item.label}>
              {collapsed ? (
                <Tooltip
                  label={item.label}
                  placement="right"
                >
                  {link}
                </Tooltip>
              ) : (
                link
              )}
              {expanded &&
                item.children?.map((child) => (
                  <NavItemSC
                    key={child.tab}
                    to={`${basePath}/${child.tab}`}
                    $active={tab === child.tab}
                    $collapsed={false}
                    $nested
                  >
                    {child.label}
                  </NavItemSC>
                ))}
            </div>
          )
        })}
      </ItemsSC>
      {collapsed ? (
        <div css={{ flex: 1 }} />
      ) : (
        <JobsSC>
          <JobsHeaderSC>Recent jobs</JobsHeaderSC>
          <WorkbenchNavJobs workbenchId={workbenchId} />
        </JobsSC>
      )}
      {/* the app sidebar's toggle */}
      <WrapWithIf
        condition={collapsed}
        wrapper={
          <Tooltip
            label="Expand"
            placement="right"
          />
        }
      >
        <ToggleSC
          type="button"
          $collapsed={collapsed}
          aria-label={collapsed ? 'Expand' : undefined}
          onClick={toggle}
        >
          {collapsed ? (
            <MenuOpenIcon color="icon-xlight" />
          ) : (
            <MenuCollapseIcon color="icon-xlight" />
          )}
          {!collapsed && 'Collapse'}
        </ToggleSC>
      </WrapWithIf>
    </NavSC>
  )
}

const NavSC = styled.nav<{ $collapsed: boolean }>(({ theme, $collapsed }) => ({
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  minHeight: 0,
  overflow: 'hidden',
  transition: 'width 0.2s ease-in-out',
  whiteSpace: 'nowrap',
  width: $collapsed ? WORKBENCH_NAV_COLLAPSED_WIDTH : WORKBENCH_NAV_WIDTH,
  '@media (prefers-reduced-motion: reduce)': { transition: 'none' },
}))

const ItemsSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  gap: theme.spacing.xxxsmall,
  padding: theme.spacing.xsmall,
}))

// Inset, rounded pills like dropdown menu items, filled like the app sidebar's
// items, which sit on the same background
const NavItemSC = styled(Link)<{
  $active: boolean
  $collapsed: boolean
  $nested?: boolean
}>(({ theme, $active, $collapsed, $nested }) => ({
  ...theme.partials.text.body2,
  alignItems: 'center',
  background: $active ? navItemFill(theme, 'active') : 'transparent',
  borderRadius: theme.borderRadiuses.medium,
  color: $active ? theme.colors.text : theme.colors['text-light'],
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.small,
  height: 32,
  // the icons line up with the recent jobs below; nested rows line their
  // labels up with their parent's
  padding: $nested
    ? `0 ${theme.spacing.xsmall} 0 calc(${theme.spacing.xsmall} + ${NAV_ICON_SIZE}px + ${theme.spacing.small})`
    : `0 ${theme.spacing.xsmall}`,
  position: 'relative',
  ...($collapsed && { justifyContent: 'center', padding: 0, width: 32 }),
  textDecoration: 'none',
  '&:hover': {
    background: $active ? undefined : navItemFill(theme, 'hover'),
    color: theme.colors.text,
  },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
  // collapsed, the in-progress dot marks the icon's corner
  ...($collapsed && {
    '& > .in-progress': { position: 'absolute', right: 4, top: 4 },
  }),
}))

// the app sidebar's collapse toggle
const ToggleSC = styled.button<{ $collapsed: boolean }>(
  ({ theme, $collapsed }) => ({
    ...theme.partials.reset.button,
    ...theme.partials.text.body2,
    alignItems: 'center',
    borderTop: theme.borders.hairline,
    color: theme.colors['text-xlight'],
    cursor: 'pointer',
    display: 'flex',
    flexShrink: 0,
    gap: theme.spacing.xsmall,
    height: 40,
    justifyContent: $collapsed ? 'center' : 'flex-start',
    padding: $collapsed ? 0 : `0 ${theme.spacing.medium}`,
    width: '100%',
    '&:hover': { background: navItemFill(theme, 'hover') },
    '&:focus-visible': { outline: theme.borders['outline-focused'] },
  })
)

// A + that folds into a − as its section opens: the vertical stroke turns flat
// onto the horizontal one, with the docs nav's springy easing
const PlusMinusSC = styled.span<{ $open: boolean }>(({ theme, $open }) => {
  const stroke = {
    backgroundColor: theme.colors['icon-xlight'],
    borderRadius: 1,
    content: '""',
    left: 0,
    position: 'absolute',
    top: 'calc(50% - 0.5px)',
    width: '100%',
    height: 1,
    transition: 'transform 0.175s cubic-bezier(.31,1.49,.64,1)',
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

const IconSC = styled.span(({ theme }) => ({
  color: theme.colors['icon-light'],
  display: 'flex',
  flexShrink: 0,
  '& svg': { height: NAV_ICON_SIZE, width: NAV_ICON_SIZE },
}))

const JobsSC = styled.div(({ theme }) => ({
  borderTop: theme.borders.hairline,
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  minHeight: 0,
  overflowY: 'auto',
  paddingBottom: theme.spacing.medium,
}))

// the devbox sidebar's section header
const JobsHeaderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  padding: `${theme.spacing.small} ${theme.spacing.medium} ${theme.spacing.xxsmall}`,
}))

const InProgressDotSC = styled.span(({ theme }) => ({
  backgroundColor: theme.colors['icon-info'],
  borderRadius: '50%',
  flexShrink: 0,
  height: 6,
  width: 6,
}))
