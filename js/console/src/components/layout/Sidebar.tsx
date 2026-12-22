import {
  CatalogIcon,
  CostManagementIcon,
  EdgeComputeIcon,
  Flex,
  FlowIcon,
  GearTrainIcon,
  GitPullIcon,
  KubernetesAltIcon,
  MenuCollapseIcon,
  MenuOpenIcon,
  PluralLogoMark,
  PluralLogoWord,
  Tooltip,
  WarningShieldIcon,
  WorkbenchIcon,
  WrapWithIf,
} from '@pluralsh/design-system'

import {
  createContext,
  Fragment,
  Dispatch,
  ReactElement,
  ReactNode,
  SetStateAction,
  use,
  useCallback,
  useEffect,
  useMemo,
} from 'react'
import { useLocation } from 'react-router-dom'
import styled from 'styled-components'

import { useDefaultCDPath } from 'components/cd/ContinuousDeployment'
import { useCDEnabled } from 'components/cd/utils/useCDEnabled'
import { PersonaConfigurationFragment } from 'generated/graphql'

import { SECURITY_ABS_PATH } from 'routes/securityRoutesConsts'

import { SETTINGS_ABS_PATH } from 'routes/settingsRoutesConst'

import { KUBERNETES_ROOT_PATH } from '../../routes/kubernetesRoutesConsts.tsx'
import { getStacksAbsPath } from '../../routes/stacksRoutesConsts.tsx'
import { useLogin } from '../contexts.tsx'

import {
  FeatureFlagContext,
  FeatureFlags,
} from 'components/flows/FeatureFlagContext.tsx'
import usePersistedState from 'components/hooks/usePersistedState.tsx'
import { SidebarItem } from 'components/utils/sidebar/SidebarItem.tsx'
import { SidebarSection } from 'components/utils/sidebar/SidebarSection.tsx'
import { TRUNCATE } from 'components/utils/truncate.ts'
import { FLOWS_ABS_PATH } from 'routes/flowRoutesConsts.tsx'
import { SELF_SERVICE_ABS_PATH } from 'routes/selfServiceRoutesConsts.tsx'
import { EDGE_ABS_PATH } from '../../routes/edgeRoutes.tsx'
import {
  WORKBENCHES_ABS_PATH,
  workbenchIdFromPath,
} from '../../routes/workbenchesRoutesConsts.tsx'
import { WorkbenchSidebarNav } from 'components/workbenches/workbench/WorkbenchSidebarNav'
import CommandPaletteShortcuts from '../commandpalette/CommandPaletteShortcuts.tsx'
import { HelpLauncher } from 'components/help/HelpLauncher.tsx'
import { ApplicationUpdateNavButton } from './ApplicationUpdateNavButton.tsx'
import { useApplicationUpdateAvailable } from './applicationUpdate.ts'
import { ProfileMenu } from './ProfileMenu.tsx'
import { StacksNavIcon } from 'components/awaiting-review/StacksNavIcon'

export const SIDEBAR_WIDTH = 64
// wide enough for a workbench's nested pages (e.g. Work items with its +/-)
export const SIDEBAR_EXPANDED_WIDTH = 200

type MenuItem = {
  text: string
  icon: ReactElement<any>
  path: string
  pathRegexp?: RegExp
  ignoreRegexp?: RegExp
  hotkeys?: string[]
  enabled?: boolean
  expandedLabel: string
  expandedContent?: ReactNode
}

type SidebarContextT = {
  isExpanded: boolean
  setIsExpanded: Dispatch<SetStateAction<boolean>>
}
export const SidebarContext = createContext<SidebarContextT>({
  isExpanded: false,
  setIsExpanded: () => {},
})
export function SidebarProvider({ children }: { children: ReactNode }) {
  const [storedExpanded, setStoredExpanded] = usePersistedState<boolean>(
    'sidebar-expanded',
    false
  )
  // on a workbench the sidebar holds its nav, so there it's expanded until the
  // user collapses it there, apart from their choice everywhere else
  const [workbenchExpanded, setWorkbenchExpanded] = usePersistedState<boolean>(
    'sidebar-expanded-workbench',
    true
  )
  const onWorkbench = !!workbenchIdFromPath(useLocation().pathname)
  const ctx = useMemo(
    () =>
      onWorkbench
        ? { isExpanded: workbenchExpanded, setIsExpanded: setWorkbenchExpanded }
        : { isExpanded: storedExpanded, setIsExpanded: setStoredExpanded },
    [
      onWorkbench,
      workbenchExpanded,
      setWorkbenchExpanded,
      storedExpanded,
      setStoredExpanded,
    ]
  )
  return <SidebarContext value={ctx}>{children}</SidebarContext>
}

// expands the sidebar as a page opens, leaving it to the user after that
export function useExpandSidebarOnMount() {
  const { setIsExpanded } = use(SidebarContext)
  useEffect(() => {
    setIsExpanded(true)
  }, [setIsExpanded])
}

// Keep hotkeys in sync with js/console/src/components/commandpalette/commands.ts.
function getMenuItems({
  isCDEnabled,
  featureFlags,
  cdPath,
  personaConfig,
  homeIcon,
}: {
  isSandbox: boolean
  isCDEnabled: boolean
  featureFlags: FeatureFlags
  cdPath: string
  personaConfig: Nullable<PersonaConfigurationFragment>
  homeIcon: ReactElement<any>
}): MenuItem[] {
  return [
    {
      text: 'Home',
      expandedLabel: 'Home',
      // the logomark beside the wordmark: the Plural logo
      expandedContent: <SidebarHomeWordmark />,
      icon: homeIcon,
      path: '/',
      hotkeys: ['shift H'],
    },
    {
      text: 'Workbenches',
      expandedLabel: 'Workbenches',
      icon: <WorkbenchIcon />,
      path: WORKBENCHES_ABS_PATH,
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.workbenches),
      hotkeys: ['shift W'],
    },
    {
      text: 'Continuous deployment',
      expandedLabel: 'CD',
      icon: <GitPullIcon />,
      path: cdPath,
      pathRegexp: /^(\/cd)|(\/cd\/.*)$/,
      ignoreRegexp: /^\/cd\/settings.*$/,
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.cd),
      hotkeys: ['shift C'],
    },
    {
      text: 'Stacks',
      expandedLabel: 'Stacks',
      icon: <StacksNavIcon />,
      path: getStacksAbsPath(''),
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.stacks),
      hotkeys: ['shift S'],
    },
    {
      text: 'Flows',
      expandedLabel: 'Flows',
      icon: <FlowIcon />,
      path: FLOWS_ABS_PATH,
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.flows),
      hotkeys: ['shift F'],
    },
    {
      text: 'Self service',
      expandedLabel: 'Self service',
      icon: <CatalogIcon />,
      path: SELF_SERVICE_ABS_PATH,
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.pullRequests),
      hotkeys: ['shift S+C'],
    },
    {
      text: 'Kubernetes',
      expandedLabel: 'Kubernetes',
      icon: <KubernetesAltIcon />,
      path: `/${KUBERNETES_ROOT_PATH}`,
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.kubernetes),
      hotkeys: ['shift K'],
    },
    ...(featureFlags.Edge
      ? [
          {
            text: 'Edge',
            expandedLabel: 'Edge',
            icon: <EdgeComputeIcon />,
            path: EDGE_ABS_PATH,
            hotkeys: ['shift E'],
          },
        ]
      : []),
    {
      text: 'Security',
      expandedLabel: 'Security',
      icon: <WarningShieldIcon />,
      path: SECURITY_ABS_PATH,
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.security),
    },
    {
      text: 'Cost management',
      expandedLabel: 'Cost management',
      icon: <CostManagementIcon />,
      path: '/cost-management',
      enabled: !!(personaConfig?.all || personaConfig?.sidebar?.cost),
      hotkeys: ['shift C+M'],
    },
    {
      text: 'Settings',
      expandedLabel: 'Settings',
      icon: <GearTrainIcon />,
      path: SETTINGS_ABS_PATH,
      enabled:
        isCDEnabled &&
        !!(personaConfig?.all || personaConfig?.sidebar?.settings),
    },
  ].filter((item) => item.enabled !== false)
}

type MenuItemPath = { path: string; pathRegexp?: RegExp; ignoreRegexp?: RegExp }
function isActiveMenuItem(
  { path, pathRegexp, ignoreRegexp }: MenuItemPath,
  currentPath: string
) {
  return (
    (path === '/' ? currentPath === path : currentPath.startsWith(path)) ||
    (!!pathRegexp &&
      (currentPath.match(pathRegexp)?.length ?? 0) > 0 &&
      (!ignoreRegexp || (currentPath.match(ignoreRegexp)?.length ?? 0) === 0))
  )
}

export function Sidebar() {
  const { isExpanded, setIsExpanded } = use(SidebarContext)
  const { me, configuration, personaConfiguration } = useLogin()
  const { featureFlags } = use(FeatureFlagContext)
  const { pathname } = useLocation()
  const workbenchId = workbenchIdFromPath(pathname)
  const isActive = useCallback(
    (menuItem: MenuItemPath) => isActiveMenuItem(menuItem, pathname),
    [pathname]
  )
  const isCDEnabled = useCDEnabled({ redirect: false })
  const defaultCDPath = useDefaultCDPath()
  const updateAvailable = useApplicationUpdateAvailable()

  const menuItems = useMemo(
    () =>
      getMenuItems({
        isSandbox: !!configuration?.isSandbox,
        isCDEnabled,
        featureFlags,
        cdPath: defaultCDPath,
        personaConfig: personaConfiguration,
        homeIcon: <SidebarLogomark />,
      }),
    [
      configuration?.isSandbox,
      isCDEnabled,
      featureFlags,
      defaultCDPath,
      personaConfiguration,
    ]
  )

  if (!me) return null

  return (
    <SidebarSC $isExpanded={isExpanded}>
      <SidebarSection
        flex={1}
        minHeight={0}
      >
        <SidebarNavItemsSC>
          {menuItems.map((item, i) => {
            // on a workbench its pages nest under Workbenches, and the current
            // page is the highlighted one
            const nested =
              item.path === WORKBENCHES_ABS_PATH && workbenchId && isExpanded
            return item.path === '/' && updateAvailable ? (
              <ApplicationUpdateNavButton key={i} />
            ) : (
              <Fragment key={i}>
                <SidebarItem
                  asLink
                  to={item.path}
                  active={!nested && isActive(item)}
                  expandedLabel={item.expandedLabel}
                  expandedContent={item.expandedContent}
                  tooltip={
                    <Flex
                      gap="small"
                      align="center"
                    >
                      {item.expandedLabel}
                      <CommandPaletteShortcuts shortcuts={item.hotkeys} />
                    </Flex>
                  }
                >
                  {item.icon}
                </SidebarItem>
                {nested && <WorkbenchSidebarNav workbenchId={workbenchId} />}
              </Fragment>
            )
          })}
        </SidebarNavItemsSC>
        <Flex flex={1} />
        <HelpLauncher />
        <ProfileMenu />
        {configuration?.consoleVersion && (
          <ConsoleVersion version={configuration.consoleVersion} />
        )}
      </SidebarSection>
      <div css={{ height: 40, width: '100%', flexShrink: 0 }}>
        <WrapWithIf
          condition={!isExpanded}
          wrapper={
            <Tooltip
              label="Expand sidebar"
              placement="right"
              css={{ whiteSpace: 'nowrap' }}
            />
          }
        >
          <ToggleSidebarButtonSC
            type="button"
            $isExpanded={isExpanded}
            onClick={(e) => {
              e.stopPropagation()
              setIsExpanded((x: boolean) => !x)
            }}
            aria-label={isExpanded ? undefined : 'Expand sidebar'}
          >
            {isExpanded ? (
              <MenuCollapseIcon color="icon-xlight" />
            ) : (
              <MenuOpenIcon color="icon-xlight" />
            )}
            {isExpanded ? 'Collapse' : null}
          </ToggleSidebarButtonSC>
        </WrapWithIf>
      </div>
    </SidebarSC>
  )
}

function ConsoleVersion({ version }: { version: string }) {
  const { isExpanded } = use(SidebarContext)
  return (
    <WrapWithIf
      condition={!isExpanded}
      wrapper={<Tooltip label={`Console version: v${version}`} />}
    >
      <ConsoleVersionSC $isExpanded={isExpanded}>
        {isExpanded ? 'Console version: ' : 'v'}
        {version}
      </ConsoleVersionSC>
    </WrapWithIf>
  )
}
// expanded, it starts where the item icons do (see `sidebarItemLayout`)
const ConsoleVersionSC = styled.span<{ $isExpanded: boolean }>(
  ({ theme, $isExpanded }) => ({
    ...TRUNCATE,
    color: theme.colors['text-xlight'],
    fontSize: '0.625rem',
    letterSpacing: '-0.025em',
    margin: theme.spacing.xsmall,
    textAlign: 'center',
    ...($isExpanded && {
      alignSelf: 'stretch',
      margin: `${theme.spacing.xsmall} 0`,
      paddingLeft: `calc(${theme.spacing.small} - ${theme.spacing.xsmall})`,
      textAlign: 'left',
    }),
  })
)

// the wordmark's box; its letters fill about three quarters of it, so this
// sets them a little larger than the labels below
const WORDMARK_HEIGHT = 19

// the expanded home item: the wordmark beside the logomark
export function SidebarHomeWordmark() {
  return (
    <WordmarkSC>
      <PluralLogoWord
        height={WORDMARK_HEIGHT}
        color="currentColor"
      />
    </WordmarkSC>
  )
}

// set further from the logomark than labels are from their icons
const WordmarkSC = styled.span(({ theme }) => ({
  display: 'flex',
  marginLeft: theme.spacing.xsmall,
}))

export function SidebarLogomark() {
  return (
    <SidebarLogoSC
      role="img"
      aria-label="Plural console"
    >
      <PluralLogoMark height={20} />
    </SidebarLogoSC>
  )
}

// the logomark, vector and in the theme's text color, in the 24px box the
// other items' icons line up with
const SidebarLogoSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  color: theme.colors.text,
  display: 'flex',
  flexShrink: 0,
  height: 24,
  justifyContent: 'center',
  marginLeft: '-0.25rem',
  marginRight: '-0.25rem',
  width: 24,
}))

const ToggleSidebarButtonSC = styled.button<{
  $isExpanded: boolean
}>(({ theme, $isExpanded }) => ({
  ...theme.partials.reset.button,
  width: '100%',
  height: '100%',
  display: 'flex',
  alignItems: 'center',
  justifyContent: $isExpanded ? 'flex-start' : 'center',
  gap: theme.spacing.xsmall,
  padding: $isExpanded ? `0 ${theme.spacing.medium}` : theme.spacing.small,
  whiteSpace: 'nowrap',
  color: theme.colors['text-xlight'],
  cursor: 'pointer',
  '&:hover': {
    background: theme.colors['fill-zero-hover'],
  },
  '&:focus-visible': {
    outline: theme.borders['outline-focused'],
  },
}))

// only the nav items scroll on short windows: the help and profile menus below are
// absolutely positioned popups that a scroll container would clip
const SidebarNavItemsSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: theme.spacing.xxsmall,
  width: '100%',
  minHeight: 0,
  overflowX: 'hidden',
  overflowY: 'auto',
  scrollbarWidth: 'none',
}))

const SidebarSC = styled.div<{
  $isExpanded: boolean
}>(({ theme, $isExpanded }) => ({
  position: 'relative',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  justifyContent: 'flex-start',
  height: '100%',
  transition: 'width 0.2s ease-in-out',
  width: $isExpanded ? SIDEBAR_EXPANDED_WIDTH : SIDEBAR_WIDTH,
  minWidth: $isExpanded ? SIDEBAR_EXPANDED_WIDTH : SIDEBAR_WIDTH,
  maxWidth: $isExpanded ? SIDEBAR_EXPANDED_WIDTH : SIDEBAR_WIDTH,
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
}))
