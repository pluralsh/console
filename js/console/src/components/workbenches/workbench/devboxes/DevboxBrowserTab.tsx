import type RFB from '@novnc/novnc/lib/rfb'
import {
  ArrowLeftIcon,
  ArrowRightIcon,
  Button,
  ExpandIcon,
  IconFrame,
  ShrinkIcon,
  Spinner,
} from '@pluralsh/design-system'
import { SelectElementIcon } from 'components/utils/icons/SelectElementIcon'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { CaptionP } from 'components/utils/typography/Text'
import { type ReactNode, useEffect, useRef, useState } from 'react'
import styled, { useTheme } from 'styled-components'
import { DevboxUnavailable } from './DevboxUnavailable'
import {
  devboxStreamSocketUrl,
  DevboxWorkspaceApi,
  ticketSubprotocols,
} from './devboxWorkspaceApi'
import {
  connectVoxl,
  VOXL_SUBPROTOCOL,
  VoxlColorScheme,
  VoxlPickedElement,
  VoxlPickResult,
} from './voxlClient'

type VncState =
  | { kind: 'connecting' }
  // pick: the stream can pick elements in the page (voxl boxes)
  | { kind: 'connected'; pick?: boolean }
  | { kind: 'disconnected'; error?: string }
type RfbClient = RFB & { focus?: (options?: FocusOptions) => void }
type BrowserClient = {
  disconnect: () => void
  focus: () => void
  pick?: (on: boolean) => void
  openWindow?: () => void
  setColorScheme?: (scheme: VoxlColorScheme) => void
}

export type DevboxBrowserPlacement = 'panel' | 'main'

// console controls sit above the desktop; the stream is the only thing on the backdrop
function DesktopChrome({
  toolbar,
  closed,
  onOpen,
  note,
  children,
}: {
  toolbar?: ReactNode
  // the browser window is gone; the desktop and its dock stay
  closed?: boolean
  onOpen?: () => void
  note?: ReactNode
  children: ReactNode
}) {
  return (
    <ShellSC>
      {toolbar && (
        <ConsoleBarSC>
          <ToolbarSC>{toolbar}</ToolbarSC>
        </ConsoleBarSC>
      )}
      <ViewSC>
        <StageSC>
          <WindowSlotSC>
            {closed && note}
            {/* hidden rather than unmounted, so the stream keeps running for the dock to reopen */}
            <WindowSC $hidden={!!closed}>{children}</WindowSC>
          </WindowSlotSC>
          {onOpen && (
            <DockSC>
              <DockButtonSC
                type="button"
                aria-label={closed ? 'Open browser' : 'Browser'}
                onClick={onOpen}
              >
                <ChromiumMark />
              </DockButtonSC>
            </DockSC>
          )}
        </StageSC>
      </ViewSC>
    </ShellSC>
  )
}

function ChromiumMark() {
  return (
    <svg
      width="32"
      height="32"
      viewBox="0 0 48 48"
      aria-hidden
    >
      <circle
        cx="24"
        cy="24"
        r="20"
        fill="#1A73E8"
      />
      <path
        d="M24 4a20 20 0 0 1 17.3 10H24z"
        fill="#EA4335"
      />
      <path
        d="M41.3 14A20 20 0 0 1 24 44V24z"
        fill="#FBBC04"
      />
      <path
        d="M24 44A20 20 0 0 1 6.7 14H24z"
        fill="#34A853"
      />
      <circle
        cx="24"
        cy="24"
        r="8"
        fill="#fff"
      />
      <circle
        cx="24"
        cy="24"
        r="6"
        fill="#1A73E8"
      />
    </svg>
  )
}

// the box's browser lives in the side panel, and can move to the main view and back
export function DevboxBrowserView({
  api,
  live,
  placement,
  onMove,
  onPick,
}: {
  api: DevboxWorkspaceApi
  live: boolean
  placement: DevboxBrowserPlacement
  onMove: () => void
  // an element picked in the page, for the prompt
  onPick?: (element: VoxlPickedElement) => void
}) {
  const stream = api.openStream
  if (!stream || !live)
    return (
      <DesktopChrome>
        <DevboxUnavailable
          title={stream ? "Instance isn't running" : 'Browser unavailable'}
          message={
            stream
              ? 'Resume the instance to view its browser.'
              : "Console doesn't serve devbox streams yet (openDevboxStream)."
          }
        />
      </DesktopChrome>
    )

  return (
    <DevboxVnc
      openStream={stream}
      placement={placement}
      onMove={onMove}
      onPick={onPick}
    />
  )
}

// boxes with voxl stream H.264 (their tickets carry its subprotocol); older
// images serve VNC for noVNC
async function connectBrowser(
  target: HTMLElement,
  openStream: NonNullable<DevboxWorkspaceApi['openStream']>,
  onState: (state: VncState) => void,
  onPick: (result: VoxlPickResult) => void,
  onTabs: (count: number) => void,
  colorScheme: () => VoxlColorScheme
): Promise<BrowserClient> {
  const ticket = await openStream({ kind: 'vnc' })
  const protocols = ticketSubprotocols(ticket)
  if (protocols.includes(VOXL_SUBPROTOCOL))
    return connectVoxl(target, devboxStreamSocketUrl(ticket), protocols, {
      onConnect: ({ pick }) => onState({ kind: 'connected', pick }),
      onDisconnect: () => onState({ kind: 'disconnected' }),
      onPick,
      onTabs,
      colorScheme: colorScheme(),
    })
  // lib/rfb is CommonJS, and the production build hands its whole exports
  // object back as the default
  const RFBClient = rfbConstructor(await import('@novnc/novnc/lib/rfb'))
  const rfb = new RFBClient(target, devboxStreamSocketUrl(ticket), {
    wsProtocols: protocols.length ? protocols : ['binary'],
  }) as RfbClient
  // the session is 1280x800; scale it into the view and the full screen
  rfb.scaleViewport = true
  rfb.resizeSession = false
  rfb.viewOnly = false
  rfb.addEventListener('connect', () => onState({ kind: 'connected' }))
  rfb.addEventListener('disconnect', () => onState({ kind: 'disconnected' }))
  return {
    disconnect: () => rfb.disconnect(),
    focus: () => rfb.focus?.(),
  }
}

type RfbConstructor = typeof import('@novnc/novnc/lib/rfb').default

export function rfbConstructor(mod: unknown): RfbConstructor {
  let m = mod as { default?: unknown }
  while (typeof m !== 'function' && m?.default) m = m.default as typeof m
  if (typeof m !== 'function')
    throw new Error("the browser client (noVNC) didn't load")
  return m as unknown as RfbConstructor
}

function DevboxVnc({
  openStream,
  placement,
  onMove,
  onPick,
}: {
  openStream: NonNullable<DevboxWorkspaceApi['openStream']>
  placement: DevboxBrowserPlacement
  onMove: () => void
  onPick?: (element: VoxlPickedElement) => void
}) {
  const frameRef = useRef<HTMLDivElement>(null)
  const targetRef = useRef<HTMLDivElement>(null)
  const clientRef = useRef<Nullable<BrowserClient>>(null)
  const [state, setState] = useState<VncState>({ kind: 'connecting' })
  const [fullscreen, setFullscreen] = useState(false)
  const [attempt, setAttempt] = useState(0)
  const [picking, setPicking] = useState(false)
  // the box's open tabs, once the daemon says (older daemons don't)
  const [tabs, setTabs] = useState<Nullable<number>>(null)
  const { popToast } = useSimpleToast()
  const picked = useRef({ onPick, popToast })
  useEffect(() => {
    picked.current = { onPick, popToast }
  })
  const colorScheme: VoxlColorScheme =
    useTheme().mode === 'light' ? 'light' : 'dark'
  const colorSchemeRef = useRef(colorScheme)
  useEffect(() => {
    colorSchemeRef.current = colorScheme
    clientRef.current?.setColorScheme?.(colorScheme)
  }, [colorScheme])

  useEffect(() => {
    let disposed = false
    setTabs(null)
    const target = targetRef.current
    if (target)
      connectBrowser(
        target,
        openStream,
        (s) => {
          if (disposed) return
          setState(s)
          if (s.kind !== 'connected') setPicking(false)
        },
        (result) => {
          if (disposed) return
          setPicking(false)
          if ('element' in result) picked.current.onPick?.(result.element)
          else if ('error' in result)
            picked.current.popToast({
              content: `Couldn't pick the element: ${result.error}`,
              severity: 'danger',
            })
        },
        (count) => {
          if (!disposed) setTabs(count)
        },
        () => colorSchemeRef.current
      )
        .then((client) => {
          if (disposed) client.disconnect()
          else clientRef.current = client
        })
        .catch((e) => {
          if (!disposed)
            setState({ kind: 'disconnected', error: (e as Error).message })
        })
    return () => {
      disposed = true
      clientRef.current?.disconnect()
      clientRef.current = null
    }
  }, [openStream, attempt])

  useEffect(() => {
    const onChange = () =>
      setFullscreen(document.fullscreenElement === frameRef.current)
    document.addEventListener('fullscreenchange', onChange)
    return () => document.removeEventListener('fullscreenchange', onChange)
  }, [])

  const toggleFullscreen = () => {
    const frame = frameRef.current
    if (!frame) return
    if (document.fullscreenElement === frame) {
      document.exitFullscreen?.()
      return
    }
    void frame.requestFullscreen?.()?.then(() => clientRef.current?.focus())
  }
  const disconnected = state.kind === 'disconnected'
  // the stream is up but its last window was closed, leaving the bare screen
  const noWindow = state.kind === 'connected' && tabs === 0
  const openBrowser = () => {
    if (disconnected) {
      setState({ kind: 'connecting' })
      setAttempt((a) => a + 1)
    } else if (noWindow) clientRef.current?.openWindow?.()
    else clientRef.current?.focus()
  }
  const fullscreenLabel = fullscreen ? 'Exit fullscreen' : 'View fullscreen'
  const canPick =
    !!onPick && state.kind === 'connected' && !!state.pick && !fullscreen
  const togglePicking = () => {
    const client = clientRef.current
    if (!client?.pick) return
    client.pick(!picking)
    setPicking(!picking)
    client.focus()
  }

  return (
    <DesktopChrome
      closed={disconnected || noWindow}
      onOpen={openBrowser}
      note={
        state.kind === 'disconnected' && state.error ? (
          <CaptionP $color="text-light">
            Couldn't reach the box's browser: {state.error}
          </CaptionP>
        ) : undefined
      }
      toolbar={
        <>
          {canPick && (
            <IconFrame
              clickable
              selected={picking}
              textValue={picking ? 'Stop selecting' : 'Select an element'}
              icon={<SelectElementIcon />}
              tooltip={
                picking
                  ? 'Stop selecting (Esc)'
                  : 'Select an element to add to your prompt'
              }
              onClick={togglePicking}
            />
          )}
          {placement === 'main' ? (
            <Button
              small
              secondary
              startIcon={<ArrowRightIcon />}
              onClick={onMove}
            >
              Move to sidebar
            </Button>
          ) : (
            <IconFrame
              clickable
              textValue="Open in main view"
              icon={<ArrowLeftIcon />}
              tooltip="Open in main view"
              onClick={onMove}
            />
          )}
          <IconFrame
            clickable
            disabled={state.kind !== 'connected'}
            textValue={fullscreenLabel}
            icon={fullscreen ? <ShrinkIcon /> : <ExpandIcon />}
            tooltip={fullscreenLabel}
            onClick={toggleFullscreen}
          />
        </>
      }
    >
      <FrameSC ref={frameRef}>
        <VncSC ref={targetRef} />
        {picking && (
          <PickHintSC>
            <CaptionP $color="text">
              Click an element to add it to your prompt · Esc to cancel
            </CaptionP>
          </PickHintSC>
        )}
        {fullscreen && (
          <FullscreenActionsSC>
            <IconFrame
              clickable
              type="floating"
              textValue="Exit fullscreen"
              icon={<ShrinkIcon />}
              tooltip="Exit fullscreen"
              onClick={toggleFullscreen}
            />
          </FullscreenActionsSC>
        )}
        {state.kind === 'connecting' && (
          <OverlaySC>
            <Spinner size={16} />
            <CaptionP $color="text-light">
              Starting the box's browser…
            </CaptionP>
          </OverlaySC>
        )}
      </FrameSC>
    </DesktopChrome>
  )
}

const ShellSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  minWidth: 0,
})

const ConsoleBarSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'flex-end',
  flexShrink: 0,
  gap: theme.spacing.xsmall,
  padding: `${theme.spacing.xsmall} ${theme.spacing.medium}`,
  backgroundColor: theme.colors['fill-accent'],
  borderBottom: theme.borders.hairline,
}))

const ViewSC = styled.div(({ theme }) => {
  const dark = theme.mode === 'dark'
  return {
    display: 'flex',
    flexDirection: 'column',
    flex: 1,
    minHeight: 0,
    minWidth: 0,
    backgroundColor: dark ? theme.colors.grey[950] : theme.colors.grey[50],
    backgroundImage: dark
      ? `linear-gradient(180deg, ${theme.colors.grey[950]} 0%, ${theme.colors.grey[900]} 46%, ${theme.colors.grey[800]} 100%)`
      : `linear-gradient(180deg, ${theme.colors.grey[25]} 0%, ${theme.colors.grey[50]} 48%, ${theme.colors.grey[100]} 100%)`,
  }
})

const ToolbarSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  minWidth: 0,
}))

const StageSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  flex: 1,
  minHeight: 0,
  minWidth: 0,
  padding: `${theme.spacing.large} ${theme.spacing.large} ${theme.spacing.medium}`,
  gap: theme.spacing.medium,
}))

const WindowSlotSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flex: 1,
  width: '100%',
  minHeight: 0,
  minWidth: 0,
})

const DockSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  padding: theme.spacing.xxsmall,
  borderRadius: 18,
  backgroundColor:
    theme.mode === 'dark' ? theme.colors.grey[900] : theme.colors['fill-zero'],
  border: theme.borders.default,
  boxShadow: theme.boxShadows.moderate,
}))

const DockButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  display: 'flex',
  padding: theme.spacing.xxsmall,
  borderRadius: theme.borderRadiuses.large,
  '&:hover': {
    backgroundColor:
      theme.mode === 'dark'
        ? theme.colors.grey[800]
        : theme.colors.grey[50],
  },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

// window chrome, larger than the control radii
const windowRadius = 10

// the box's browser is a 1280-wide session; keep the window near that so the backdrop stays visible
const windowMaxWidth = 1120

const WindowSC = styled.div<{ $hidden?: boolean }>(({ theme, $hidden }) => ({
  display: $hidden ? 'none' : 'flex',
  flexDirection: 'column',
  flex: '0 1 auto',
  width: '100%',
  maxWidth: windowMaxWidth,
  height: '100%',
  maxHeight: '100%',
  minHeight: 0,
  minWidth: 0,
  overflow: 'hidden',
  borderRadius: windowRadius,
  border: theme.borders.default,
  backgroundColor: theme.colors['fill-zero'],
  boxShadow: theme.boxShadows.moderate,
}))

const FrameSC = styled.div(({ theme }) => ({
  position: 'relative',
  display: 'flex',
  flex: 1,
  minHeight: 0,
  overflow: 'hidden',
  backgroundColor: theme.colors['fill-zero'],
  '&:fullscreen': {
    borderRadius: 0,
  },
}))

const VncSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flex: 1,
  minHeight: 0,
  minWidth: 0,
  overflow: 'hidden',
})

// sits above the page without taking the pointer, which the page needs to pick
const PickHintSC = styled.div(({ theme }) => ({
  position: 'absolute',
  top: theme.spacing.small,
  left: '50%',
  transform: 'translateX(-50%)',
  padding: `${theme.spacing.xxsmall} ${theme.spacing.small}`,
  borderRadius: theme.borderRadiuses.medium,
  border: theme.borders['outline-focused'],
  backgroundColor: theme.colors['fill-one'],
  boxShadow: theme.boxShadows.moderate,
  pointerEvents: 'none',
  whiteSpace: 'nowrap',
}))

const FullscreenActionsSC = styled.div(({ theme }) => ({
  position: 'absolute',
  top: theme.spacing.small,
  right: theme.spacing.small,
}))

const OverlaySC = styled.div(({ theme }) => ({
  position: 'absolute',
  inset: 0,
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  justifyContent: 'center',
  gap: theme.spacing.small,
  padding: theme.spacing.large,
  textAlign: 'center',
}))
