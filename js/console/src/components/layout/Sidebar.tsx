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
// The app's two modes. On a workbench the sidebar holds that workbench's pages
// (workbench mode); elsewhere, the infra pages (infra mode). Pages that belong to
// both (the workbenches list, settings, your profile) keep the mode the user came
// from, so opening the workbenches list from a workbench doesn't leave it.
export type SidebarMode =
  | { mode: 'infra'; workbenchId?: never }
  | { mode: 'workbench'; workbenchId: string }

const INFRA_MODE: SidebarMode = { mode: 'infra' }

const SHARED_PATHS = [WORKBENCHES_ABS_PATH, SETTINGS_ABS_PATH, '/profile']

// the mode a page sets, or null for one that keeps the current mode
export function sidebarModeForPath(pathname: string): SidebarMode | null {
  const workbenchId = workbenchIdFromPath(pathname)
  if (workbenchId) return { mode: 'workbench', workbenchId }
  if (
    SHARED_PATHS.some(
      (path) => pathname === path || pathname.startsWith(`${path}/`)
    )
  )
    return null
  return INFRA_MODE
}

export const SidebarModeContext = createContext<SidebarMode>(INFRA_MODE)

export function SidebarProvider({ children }: { children: ReactNode }) {
  const { pathname } = useLocation()
  const [storedMode, setStoredMode] = usePersistedState<SidebarMode>(
    'sidebar-mode',
    INFRA_MODE
  )
  const pathMode = sidebarModeForPath(pathname)
  const mode = pathMode ?? storedMode
  // remembered as it changes (during render, rather than in an effect), for
  // the shared pages and the next visit
  if (
    pathMode &&
    (pathMode.mode !== storedMode.mode ||
      pathMode.workbenchId !== storedMode.workbenchId)
  )
    setStoredMode(pathMode)

  const [storedExpanded, setStoredExpanded] = usePersistedState<boolean>(
    'sidebar-expanded',
    false
  )
  // in workbench mode the sidebar holds the workbench's pages, so there it's
  // expanded until the user collapses it there, apart from their choice in
  // infra mode
  const [workbenchExpanded, setWorkbenchExpanded] = usePersistedState<boolean>(
    'sidebar-expanded-workbench',
    true
  )
  const inWorkbench = mode.mode === 'workbench'
  const ctx = useMemo(
    () =>
      inWorkbench
        ? { isExpanded: workbenchExpanded, setIsExpanded: setWorkbenchExpanded }
        : { isExpanded: storedExpanded, setIsExpanded: setStoredExpanded },
    [
      inWorkbench,
      workbenchExpanded,
      setWorkbenchExpanded,
      storedExpanded,
      setStoredExpanded,
    ]
  )
  return (
    <SidebarModeContext value={mode}>
      <SidebarContext value={ctx}>{children}</SidebarContext>
    </SidebarModeContext>
  )
}

export const useSidebarMode = () => use(SidebarModeContext)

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
  const sidebarMode = useSidebarMode()
  const { me, configuration, personaConfiguration } = useLogin()
  const { featureFlags } = use(FeatureFlagContext)
  const { pathname } = useLocation()
  const onWorkbench = !!workbenchIdFromPath(pathname)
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

  // workbench mode keeps only the home logo, Workbenches and Settings, and
  // puts the workbench's pages between them
  const shown =
    sidebarMode.mode === 'workbench'
      ? menuItems.filter(
          (item) => item.path === '/' || item.path === WORKBENCHES_ABS_PATH
        )
      : menuItems
  const settings =
    sidebarMode.mode === 'workbench'
      ? menuItems.find((item) => item.path === SETTINGS_ABS_PATH)
      : undefined

  const renderItem = (item: MenuItem) =>
    item.path === '/' && updateAvailable ? (
      <ApplicationUpdateNavButton key={item.path} />
    ) : (
      <SidebarItem
        key={item.path}
        asLink
        to={item.path}
        // a workbench's own pages are its pages' items, not Workbenches
        active={
          isActive(item) && !(item.path === WORKBENCHES_ABS_PATH && onWorkbench)
        }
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
    )

  return (
    <SidebarSC $isExpanded={isExpanded}>
      <SidebarSection
        flex={1}
        minHeight={0}
      >
        <SidebarNavItemsSC>
          {shown.map(renderItem)}
          {sidebarMode.mode === 'workbench' && (
            <WorkbenchSidebarNav workbenchId={sidebarMode.workbenchId} />
          )}
          {settings && renderItem(settings)}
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
