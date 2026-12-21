import {
  CaretDownIcon,
  CodeIcon,
  DashboardIcon,
  FolderIcon,
  ICON_FRAME_ICON_SIZE,
  ListIcon,
  RocketIcon,
  TestTubeIcon,
  TicketIcon,
} from '@pluralsh/design-system'
import { ReactNode } from 'react'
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
import styled from 'styled-components'
import { navItemFill, WorkbenchNavJobs } from './WorkbenchNavJobs'

export const WORKBENCH_NAV_WIDTH = 240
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
  const items: NavItem[] = [
    { label: 'Launch', icon: <RocketIcon />, tab: '' },
    { label: 'Code', icon: <CodeIcon />, tab: WORKBENCH_DEVBOXES_REL_PATH },
    {
      label: 'Jobs',
      icon: <ListIcon />,
      tab: WORKBENCH_JOBS_REL_PATH,
      badge: hasInProgressJobs && <InProgressDotSC />,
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
    <NavSC>
      <ItemsSC>
        {items.map((item) => {
          const expanded = !!item.children?.some((c) => c.tab === tab)

          return (
            <div key={item.label}>
              <NavItemSC
                to={item.tab ? `${basePath}/${item.tab}` : basePath}
                $active={!item.children && tab === item.tab}
                aria-expanded={item.children ? expanded : undefined}
              >
                <IconSC>{item.icon}</IconSC>
                <span css={{ flex: 1 }}>{item.label}</span>
                {item.badge}
                {item.children && (
                  <CaretDownIcon
                    size={10}
                    color="icon-xlight"
                    css={{
                      transform: expanded ? undefined : 'rotate(-90deg)',
                      transition: 'transform 0.15s ease',
                    }}
                  />
                )}
              </NavItemSC>
              {expanded &&
                item.children?.map((child) => (
                  <NavItemSC
                    key={child.tab}
                    to={`${basePath}/${child.tab}`}
                    $active={tab === child.tab}
                    $nested
                  >
                    {child.label}
                  </NavItemSC>
                ))}
            </div>
          )
        })}
      </ItemsSC>
      <JobsSC>
        <JobsHeaderSC>Recent jobs</JobsHeaderSC>
        <WorkbenchNavJobs workbenchId={workbenchId} />
      </JobsSC>
    </NavSC>
  )
}

const NavSC = styled.nav(({ theme }) => ({
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  minHeight: 0,
  width: WORKBENCH_NAV_WIDTH,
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
const NavItemSC = styled(Link)<{ $active: boolean; $nested?: boolean }>(
  ({ theme, $active, $nested }) => ({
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
    textDecoration: 'none',
    '&:hover': {
      background: $active ? undefined : navItemFill(theme, 'hover'),
      color: theme.colors.text,
    },
    '&:focus-visible': { outline: theme.borders['outline-focused'] },
  })
)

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
