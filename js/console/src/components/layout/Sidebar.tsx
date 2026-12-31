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
  Fragment,
  KeyboardEvent,
  PointerEvent,
  SetStateAction,
  use,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react'
import { clamp, omit } from 'lodash'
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

export const SIDEBAR_WIDTH = '4rem'
export const SIDEBAR_COLLAPSED_WIDTH_PX = 64
// the expanded sidebar's width is the user's, dragged between these; the
// default is wide enough for a workbench's nested pages (e.g. Work items)
export const SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX = 224
export const SIDEBAR_MIN_EXPANDED_WIDTH_PX = 160
export const SIDEBAR_MAX_EXPANDED_WIDTH_PX = 400
// dragged narrower than this, the sidebar collapses (and wider, expands)
const SIDEBAR_COLLAPSE_AT_PX =
  (SIDEBAR_COLLAPSED_WIDTH_PX + SIDEBAR_MIN_EXPANDED_WIDTH_PX) / 2

const clampExpandedWidth = (width: number) =>
  clamp(
    Number.isFinite(width) ? width : SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX,
    SIDEBAR_MIN_EXPANDED_WIDTH_PX,
    SIDEBAR_MAX_EXPANDED_WIDTH_PX
  )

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

type SidebarWidthContextT = {
  // the sidebar's current width, collapsed or not
  width: number
  // the width it has when expanded
  expandedWidth: number
  setExpandedWidth: (width: number) => void
}
export const SidebarWidthContext = createContext<SidebarWidthContextT>({
  width: SIDEBAR_COLLAPSED_WIDTH_PX,
  expandedWidth: SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX,
  setExpandedWidth: () => {},
})
export const useSidebarWidth = () => use(SidebarWidthContext)
// The app's two modes. On a workbench the sidebar nests that workbench's pages
// under Workbenches (workbench mode); elsewhere, it doesn't (infra mode). Pages
// that belong to both (the workbenches list, settings, your profile) keep the
// mode the user came from, so opening the workbenches list from a workbench
// doesn't leave it.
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

const sameMode = (a: SidebarMode, b: SidebarMode) =>
  a.mode === b.mode && a.workbenchId === b.workbenchId

// The mode each history entry was shown in, by its location key, so going back
// or forward to a shared page shows the mode it had rather than the one the
// user is leaving. Kept for the tab's session, as browser history is.
const MODE_HISTORY_STORAGE_KEY = 'plural-sidebar-mode-history'
const MODE_HISTORY_LIMIT = 200
// the key of an entry the router didn't create (a typed URL or a fresh tab),
// which every such load in the tab shares
const INITIAL_LOCATION_KEY = 'default'

type ModeHistory = Record<string, SidebarMode>

function readModeHistory(): ModeHistory {
  try {
    const parsed = JSON.parse(
      sessionStorage.getItem(MODE_HISTORY_STORAGE_KEY) ?? '{}'
    )
    return parsed && typeof parsed === 'object' ? parsed : {}
  } catch {
    return {}
  }
}

function writeModeHistory(history: ModeHistory) {
  // object keys keep their insertion order, so the oldest go first
  const keys = Object.keys(history)
  const kept = Object.fromEntries(
    keys
      .slice(Math.max(0, keys.length - MODE_HISTORY_LIMIT))
      .map((key) => [key, history[key]])
  )
  try {
    sessionStorage.setItem(MODE_HISTORY_STORAGE_KEY, JSON.stringify(kept))
  } catch {
    // storage full or unavailable: back and forward fall back to the last mode
  }
}

export const SidebarModeContext = createContext<SidebarMode>(INFRA_MODE)

function useHistorySidebarMode(): SidebarMode {
  const { pathname, key } = useLocation()
  // the last mode shown, for shared pages newly navigated to (and new tabs)
  const [lastMode, setLastMode] = usePersistedState<SidebarMode>(
    'sidebar-mode',
    INFRA_MODE
  )
  const [modeHistory, setModeHistory] = useState<ModeHistory>(() => {
    // a fresh load's entry shares its key with every other in the tab, so
    // what's stored for it may be another page's
    return omit(readModeHistory(), INITIAL_LOCATION_KEY)
  })

  const mode = sidebarModeForPath(pathname) ?? modeHistory[key] ?? lastMode

  // remembered as it changes (during render, rather than in an effect)
  if (!modeHistory[key] || !sameMode(modeHistory[key], mode))
    // moved to the end, as the newest
    setModeHistory({ ...omit(modeHistory, key), [key]: mode })
  if (!sameMode(lastMode, mode)) setLastMode(mode)

  useEffect(() => writeModeHistory(modeHistory), [modeHistory])

  return mode
}

export function SidebarProvider({ children }: { children: ReactNode }) {
  const mode = useHistorySidebarMode()

  const [isExpanded, setIsExpanded] = usePersistedState<boolean>(
    'sidebar-expanded',
    false
  )
  const ctx = useMemo(
    () => ({ isExpanded, setIsExpanded }),
    [isExpanded, setIsExpanded]
  )

  const [storedExpandedWidth, setStoredExpandedWidth] =
    usePersistedState<number>(
      'sidebar-width',
      SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX,
      300
    )
  const expandedWidth = clampExpandedWidth(storedExpandedWidth)
  const widthCtx = useMemo(
    () => ({
      width: isExpanded ? expandedWidth : SIDEBAR_COLLAPSED_WIDTH_PX,
      expandedWidth,
      setExpandedWidth: (width: number) =>
        setStoredExpandedWidth(clampExpandedWidth(width)),
    }),
    [isExpanded, expandedWidth, setStoredExpandedWidth]
  )

  return (
    <SidebarModeContext value={mode}>
      <SidebarContext value={ctx}>
        <SidebarWidthContext value={widthCtx}>{children}</SidebarWidthContext>
      </SidebarContext>
    </SidebarModeContext>
  )
}

export const useSidebarMode = () => use(SidebarModeContext)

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
  const { width } = useSidebarWidth()
  const [isResizing, setIsResizing] = useState(false)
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

  // a workbench's pages nest under Workbenches (or the home logo, for personas
  // without it), pushing the items below them down
  const nestUnderPath = menuItems.some(
    (item) => item.path === WORKBENCHES_ABS_PATH
  )
    ? WORKBENCHES_ABS_PATH
    : '/'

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
        // the logo stands apart from the items below it
        style={item.path === '/' ? { marginBottom: '0.5rem' } : undefined}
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
    <SidebarSC
      $isResizing={isResizing}
      style={{ '--sidebar-width': `${width}px` }}
    >
      <SidebarSection
        flex={1}
        minHeight={0}
      >
        <SidebarNavItemsSC>
          {menuItems.map((item) => (
            <Fragment key={item.path}>
              {renderItem(item)}
              {item.path === nestUnderPath &&
                sidebarMode.mode === 'workbench' && (
                  <WorkbenchSidebarNav workbenchId={sidebarMode.workbenchId} />
                )}
            </Fragment>
          ))}
        </SidebarNavItemsSC>
        <Flex flex={1} />
        <HelpLauncher />
        <ProfileMenu />
        {configuration?.consoleVersion && (
          <ConsoleVersion version={configuration.consoleVersion} />
        )}
      </SidebarSection>
      <div css={{ height: '2.5rem', width: '100%', flexShrink: 0 }}>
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
      <SidebarResizeHandle onResizingChange={setIsResizing} />
    </SidebarSC>
  )
}

const RESIZE_KEYBOARD_STEP_PX = 16

// Drags the sidebar's right edge: wider or narrower within its expanded range,
// and past its collapse point to collapse or expand it. Arrow keys step it, and
// double-clicking resets it.
export function SidebarResizeHandle({
  onResizingChange,
}: {
  onResizingChange: (isResizing: boolean) => void
}) {
  const { isExpanded, setIsExpanded } = use(SidebarContext)
  const { width, expandedWidth, setExpandedWidth } = useSidebarWidth()
  const dragStart = useRef<{ x: number; width: number } | null>(null)

  const resizeTo = (newWidth: number) => {
    if (newWidth < SIDEBAR_COLLAPSE_AT_PX) {
      if (isExpanded) setIsExpanded(false)
      return
    }
    if (!isExpanded) setIsExpanded(true)
    setExpandedWidth(newWidth)
  }

  const endDrag = (e: PointerEvent) => {
    if (!dragStart.current) return
    dragStart.current = null
    onResizingChange(false)
    if (e.currentTarget.hasPointerCapture?.(e.pointerId))
      e.currentTarget.releasePointerCapture(e.pointerId)
  }

  return (
    <SidebarResizeHandleSC
      role="separator"
      aria-orientation="vertical"
      aria-label="Resize sidebar"
      aria-valuemin={SIDEBAR_COLLAPSED_WIDTH_PX}
      aria-valuemax={SIDEBAR_MAX_EXPANDED_WIDTH_PX}
      aria-valuenow={width}
      tabIndex={0}
      onPointerDown={(e: PointerEvent) => {
        if (e.button !== 0) return
        e.preventDefault()
        dragStart.current = { x: e.clientX, width }
        onResizingChange(true)
        e.currentTarget.setPointerCapture?.(e.pointerId)
      }}
      onPointerMove={(e: PointerEvent) => {
        if (dragStart.current)
          resizeTo(dragStart.current.width + e.clientX - dragStart.current.x)
      }}
      onPointerUp={endDrag}
      onPointerCancel={endDrag}
      onLostPointerCapture={endDrag}
      onDoubleClick={() => {
        setIsExpanded(true)
        setExpandedWidth(SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX)
      }}
      onKeyDown={(e: KeyboardEvent) => {
        if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return
        e.preventDefault()
        e.stopPropagation()
        const step =
          e.key === 'ArrowRight'
            ? RESIZE_KEYBOARD_STEP_PX
            : -RESIZE_KEYBOARD_STEP_PX
        // stepping narrower than the narrowest expanded width collapses it
        if (isExpanded && expandedWidth + step < SIDEBAR_MIN_EXPANDED_WIDTH_PX)
          setIsExpanded(false)
        else if (!isExpanded && step > 0) setIsExpanded(true)
        else if (isExpanded) setExpandedWidth(expandedWidth + step)
      }}
    />
  )
}

const RESIZE_HANDLE_WIDTH_PX = 8

// straddles the sidebar's border, showing a line in the accent color as it's
// hovered or dragged
const SidebarResizeHandleSC = styled.div(({ theme }) => ({
  position: 'absolute',
  top: 0,
  right: -RESIZE_HANDLE_WIDTH_PX / 2,
  width: RESIZE_HANDLE_WIDTH_PX,
  height: '100%',
  zIndex: 1,
  cursor: 'ew-resize',
  touchAction: 'none',
  display: 'flex',
  justifyContent: 'center',
  '&::before': {
    content: '""',
    width: 2,
    height: '100%',
    background: 'transparent',
    transition: 'background 0.1s ease-in-out',
  },
  '&:hover::before, &:active::before, &:focus-visible::before': {
    background: theme.colors['border-primary'],
  },
  '&:focus-visible': { outline: 'none' },
}))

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
      paddingLeft: theme.spacing.small,
      textAlign: 'left',
    }),
  })
)

// the wordmark's box; its letters fill about three quarters of it, so this
// sets them a little larger than the labels below
const WORDMARK_HEIGHT = '1.1875rem'

// the expanded home item: the wordmark beside the logomark
export function SidebarHomeWordmark() {
  return (
    <WordmarkSC>
      <PluralLogoWord color="currentColor" />
    </WordmarkSC>
  )
}

// set further from the logomark than labels are from their icons
const WordmarkSC = styled.span(({ theme }) => ({
  display: 'flex',
  marginLeft: theme.spacing.xsmall,
  // kept at its size, unlike the items' icons
  '&& svg': { height: WORDMARK_HEIGHT, width: 'auto' },
}))

export function SidebarLogomark() {
  return (
    <SidebarLogoSC
      role="img"
      aria-label="Plural console"
    >
      <PluralLogoMark />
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
  height: '1.5rem',
  justifyContent: 'center',
  marginLeft: '-0.25rem',
  marginRight: '-0.25rem',
  width: '1.5rem',
  // kept at its size, larger than the items' icons
  '&& svg': { height: '1.25rem', width: 'auto' },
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
  // its icon in line with the items' (the section's padding and theirs)
  padding: $isExpanded ? `0 ${theme.spacing.large}` : theme.spacing.small,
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
  gap: theme.spacing.xxxsmall,
  width: '100%',
  minHeight: 0,
  overflowX: 'hidden',
  overflowY: 'auto',
  scrollbarWidth: 'none',
}))

// its width is a variable (see `SidebarWidthContext`) so dragging it doesn't
// generate a class per pixel
const SidebarSC = styled.div<{
  $isResizing: boolean
}>(({ theme, $isResizing }) => ({
  position: 'relative',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  justifyContent: 'flex-start',
  height: '100%',
  // following the pointer as it's dragged
  transition: $isResizing ? 'none' : 'width 0.2s ease-in-out',
  width: 'var(--sidebar-width)',
  minWidth: 'var(--sidebar-width)',
  maxWidth: 'var(--sidebar-width)',
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
}))
