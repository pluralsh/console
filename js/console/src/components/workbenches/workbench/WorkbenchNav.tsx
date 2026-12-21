import {
  CaretDownIcon,
  CaretRightIcon,
  ChecklistIcon,
  CheckedShieldIcon,
  FolderIcon,
  ListIcon,
  MonitorIcon,
  RocketIcon,
  TerminalIcon,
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
import { WorkbenchNavJobs } from './WorkbenchNavJobs'

export const WORKBENCH_NAV_WIDTH = 232

type NavItem = {
  label: string
  icon: ReactNode
  // the first path segment under the workbench, '' for launch
  tab: string
  children?: { label: string; tab: string }[]
  badge?: ReactNode
}

// The workbench's left nav: its pages on top, and a small status grouped list
// of recent jobs below. `actions` sit in the header, beside the workbench name.
export function WorkbenchNav({
  workbenchId,
  basePath,
  tab,
  filesEnabled,
  hasInProgressJobs,
  actions,
}: {
  workbenchId: string
  basePath: string
  tab: string
  filesEnabled: boolean
  hasInProgressJobs: boolean
  actions: ReactNode
}) {
  const items: NavItem[] = [
    { label: 'Launch', icon: <RocketIcon />, tab: '' },
    { label: 'Code', icon: <TerminalIcon />, tab: WORKBENCH_DEVBOXES_REL_PATH },
    {
      label: 'Jobs',
      icon: <ListIcon />,
      tab: WORKBENCH_JOBS_REL_PATH,
      badge: hasInProgressJobs && <InProgressDotSC />,
    },
    {
      label: 'Monitoring',
      icon: <MonitorIcon />,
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
      label: 'Work Items',
      icon: <ChecklistIcon />,
      tab: WORKBENCHES_ISSUES_REL_PATH,
      children: [
        { label: 'Issues', tab: WORKBENCHES_ISSUES_REL_PATH },
        { label: 'Alerts', tab: WORKBENCHES_ALERTS_REL_PATH },
      ],
    },
    {
      label: 'Evals',
      icon: <CheckedShieldIcon />,
      tab: WORKBENCHES_EVALS_REL_PATH,
    },
  ]

  return (
    <NavSC>
      <ActionsSC>{actions}</ActionsSC>
      <ItemsSC>
        {items.map((item) => {
          const childTabs = item.children?.map((c) => c.tab) ?? []
          const expanded = childTabs.includes(tab)
          const active = item.children ? expanded : tab === item.tab

          return (
            <div key={item.label}>
              <NavLinkSC
                to={item.tab ? `${basePath}/${item.tab}` : basePath}
                $active={active && !expanded}
              >
                {item.icon}
                <span css={{ flex: 1 }}>{item.label}</span>
                {item.badge}
                {item.children &&
                  (expanded ? (
                    <CaretDownIcon size={10} />
                  ) : (
                    <CaretRightIcon size={10} />
                  ))}
              </NavLinkSC>
              {expanded &&
                item.children?.map((child) => (
                  <SubLinkSC
                    key={child.tab}
                    to={`${basePath}/${child.tab}`}
                    $active={tab === child.tab}
                  >
                    {child.label}
                  </SubLinkSC>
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

const ActionsSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  gap: theme.spacing.xsmall,
  justifyContent: 'flex-end',
  padding: `${theme.spacing.small}px ${theme.spacing.small}px 0`,
}))

const ItemsSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  padding: theme.spacing.small,
}))

const NavLinkSC = styled(Link)<{ $active: boolean }>(({ theme, $active }) => ({
  ...theme.partials.text.body2,
  alignItems: 'center',
  backgroundColor: $active ? theme.colors['fill-zero-selected'] : 'transparent',
  borderRadius: theme.borderRadiuses.medium,
  color: $active ? theme.colors.text : theme.colors['text-light'],
  display: 'flex',
  gap: theme.spacing.small,
  padding: `${theme.spacing.xsmall}px ${theme.spacing.small}px`,
  textDecoration: 'none',
  '&:hover': {
    backgroundColor: theme.colors['fill-zero-hover'],
    color: theme.colors.text,
  },
}))

const SubLinkSC = styled(Link)<{ $active: boolean }>(({ theme, $active }) => ({
  ...theme.partials.text.body2,
  backgroundColor: $active ? theme.colors['fill-zero-selected'] : 'transparent',
  borderRadius: theme.borderRadiuses.medium,
  color: $active ? theme.colors.text : theme.colors['text-light'],
  display: 'block',
  margin: `${theme.spacing.xxsmall}px 0 0`,
  padding: `${theme.spacing.xsmall}px ${theme.spacing.small}px ${theme.spacing.xsmall}px ${theme.spacing.xlarge + theme.spacing.xsmall}px`,
  textDecoration: 'none',
  '&:hover': {
    backgroundColor: theme.colors['fill-zero-hover'],
    color: theme.colors.text,
  },
}))

const JobsSC = styled.div(({ theme }) => ({
  borderTop: theme.borders.hairline,
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
  minHeight: 0,
  overflowY: 'auto',
  padding: theme.spacing.small,
}))

const JobsHeaderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  padding: `0 ${theme.spacing.xsmall}px`,
}))

const InProgressDotSC = styled.span(({ theme }) => ({
  backgroundColor: theme.colors['icon-info'],
  borderRadius: '50%',
  flexShrink: 0,
  height: 6,
  width: 6,
}))
