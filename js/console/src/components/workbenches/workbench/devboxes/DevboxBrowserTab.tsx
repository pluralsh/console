import type RFB from '@novnc/novnc/lib/rfb'
import {
  AgentLoadingIcon,
  ArrowLeftIcon,
  ArrowRightIcon,
  Button,
  ExpandIcon,
  IconFrame,
  ShrinkIcon,
  styledThemeDark,
} from '@pluralsh/design-system'
import { SelectElementIcon } from 'components/utils/icons/SelectElementIcon'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { Body2P, CaptionP } from 'components/utils/typography/Text'
import { type ReactNode, useEffect, useRef, useState } from 'react'
import styled, { ThemeProvider } from 'styled-components'
import { DevboxNotRunning, DevboxUnavailable } from './DevboxUnavailable'
import { isInstanceStartingError } from './devboxErrors'
import {
  devboxStreamSocketUrl,
  DevboxWorkspaceApi,
  ticketSubprotocols,
} from './devboxWorkspaceApi'
import {
  connectVoxl,
  VOXL_SUBPROTOCOL,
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
  refit?: () => void
}

// what the dock opens once the box's last window was closed: opening a stream
// with a url opens it in a new tab
const REOPEN_URL = 'about:blank'
// older consoles only let the browser open http(s) urls
const REOPEN_FALLBACK_URL = 'https://www.google.com/'
// The box answers once it has asked Chromium for the tab, not once a window
// shows, so a reopen fails if the screen isn't back by then.
const REOPEN_TIMEOUT_MS = 15_000
// Older boxes open the tab but never answer, so the console refits the new
// window onto the screen on a schedule rather than waiting for the reply.
const REOPEN_REFIT_MS = [1000, 2500, 5000]
// how an older box's unanswered reopen fails; the tab still opens
const UNANSWERED_REOPEN = /dropped mid-request/
// how long to wait before opening the browser again while the box wakes
const STARTING_RETRY_MS = 5000

export type DevboxBrowserPlacement = 'panel' | 'main'

// console controls sit above the desktop; the stream is the only thing on the backdrop
function DesktopChrome({
  toolbar,
  closed,
  opening,
  onOpen,
  note,
  children,
}: {
  toolbar?: ReactNode
  // the browser window is gone; the desktop and its dock stay
  closed?: boolean
  // a window was asked for and the screen is still black
  opening?: boolean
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
            <WindowSC $hidden={!!closed}>
              {children}
              {opening && (
                // lets clicks through, in case the black is a page after all
                <OpeningSC role="status">
                  {/* the box's screen is black whatever the console theme */}
                  <ThemeProvider theme={styledThemeDark}>
                    <LoadingLabel>Opening the browser</LoadingLabel>
                  </ThemeProvider>
                </OpeningSC>
              )}
            </WindowSC>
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

// the thread's working look: the agent icon beside a shimmering label
function LoadingLabel({ children }: { children: ReactNode }) {
  return (
    <LoadingLabelSC>
      <AgentLoadingIcon
        size={14}
        variant="cursorEq"
      />
      <Body2P
        as="span"
        $color="text-xlight"
        $shimmer
      >
        {children}
      </Body2P>
    </LoadingLabelSC>
  )
}

// Chromium's product logo (chrome/app/theme/chromium/product_logo.svg)
function ChromiumMark() {
  return (
    <svg
      width="32"
      height="32"
      viewBox="0 0 256 256"
      fill="none"
      aria-hidden
    >
      <path
        d="M128 191.995c35.346 0 64-28.654 64-64 0-35.347-28.654-64-64-64-35.346 0-64 28.654-64 64 0 35.346 28.654 64 64 64Z"
        fill="#fff"
      />
      <path
        d="M96.01 183.41a63.681 63.681 0 0 1-23.42-23.43l-.007.004-55.425-96a128.027 128.027 0 0 0 110.841 192.018l55.436-96.018a63.985 63.985 0 0 1-16.465 18.775 64.007 64.007 0 0 1-70.96 4.651Z"
        fill="#669DF6"
      />
      <path
        d="M191.991 127.984a63.683 63.683 0 0 1-8.581 31.996l.007.004-55.426 96a128.029 128.029 0 0 0 110.872-192H127.991a64 64 0 0 1 64 64Z"
        fill="#AECBFA"
      />
      <path
        d="M128 180c28.719 0 52-23.281 52-52s-23.281-52-52-52-52 23.281-52 52 23.281 52 52 52Z"
        fill="#1A73E8"
      />
      <path
        d="M95.99 72.59a63.684 63.684 0 0 1 32.001-8.566v-.008h110.851A128.035 128.035 0 0 0 127.991.026 128.028 128.028 0 0 0 17.13 63.999l55.436 96.018a64.003 64.003 0 0 1 4.65-70.961A64 64 0 0 1 95.991 72.59Z"
        fill="#1967D2"
      />
    </svg>
  )
}

// the box's browser lives in the side panel, and can move to the main view and back
export function DevboxBrowserView({
  instanceId,
  api,
  live,
  placement,
  onMove,
  onPick,
}: {
  instanceId: string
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
        {stream ? (
          <DevboxNotRunning
            instanceId={instanceId}
            action="view its browser"
          />
        ) : (
          <DevboxUnavailable
            title="Browser unavailable"
            message="The browser isn't available for this devbox yet."
          />
        )}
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
  onBlank: (blank: boolean) => void
): Promise<BrowserClient> {
  const ticket = await openStream({ kind: 'vnc' })
  const protocols = ticketSubprotocols(ticket)
  if (protocols.includes(VOXL_SUBPROTOCOL))
    return connectVoxl(target, devboxStreamSocketUrl(ticket), protocols, {
      onConnect: ({ pick }) => onState({ kind: 'connected', pick }),
      onDisconnect: () => onState({ kind: 'disconnected' }),
      onPick,
      onBlank,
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
  // the box's screen is black: Chromium's last window was closed
  const [blank, setBlank] = useState(false)
  const [reopening, setReopening] = useState(false)
  const [reopenError, setReopenError] = useState<Nullable<string>>(null)
  // set synchronously, so clicks while a reopen is pending don't each open a tab
  const reopenPending = useRef(false)
  const reopenTimer = useRef<ReturnType<typeof setTimeout>>(undefined)
  const refitTimers = useRef<ReturnType<typeof setTimeout>[]>([])
  const refitPending = useRef(false)
  const { popToast } = useSimpleToast()
  const picked = useRef({ onPick, popToast })
  useEffect(() => {
    picked.current = { onPick, popToast }
  })
  const clearRefits = () => {
    refitTimers.current.forEach(clearTimeout)
    refitTimers.current = []
  }
  const endReopen = (error: Nullable<string>) => {
    clearTimeout(reopenTimer.current)
    clearRefits()
    reopenPending.current = false
    setReopening(false)
    setReopenError(error)
  }
  useEffect(
    () => () => {
      clearTimeout(reopenTimer.current)
      refitTimers.current.forEach(clearTimeout)
    },
    []
  )

  useEffect(() => {
    let disposed = false
    let retry: ReturnType<typeof setTimeout> | undefined
    const target = targetRef.current
    if (target)
      connectBrowser(
        target,
        openStream,
        (s) => {
          if (disposed) return
          setState(s)
          if (s.kind !== 'connected') {
            setPicking(false)
            setBlank(false)
          }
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
        (b) => {
          if (disposed) return
          setBlank(b)
          if (b) return
          // a window is back, from the dock or not, at its default size
          refitPending.current = true
          endReopen(null)
        }
      )
        .then((client) => {
          if (disposed) client.disconnect()
          else clientRef.current = client
        })
        .catch((e) => {
          if (disposed) return
          // a waking box answers before it's up: wait and open again
          if (isInstanceStartingError(e as Error)) {
            setState({
              kind: 'disconnected',
              error: 'the box is still starting; trying again shortly',
            })
            retry = setTimeout(
              () => setAttempt((a) => a + 1),
              STARTING_RETRY_MS
            )
            return
          }
          setState({ kind: 'disconnected', error: (e as Error).message })
        })
    return () => {
      disposed = true
      clearTimeout(retry)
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
  const noWindow = state.kind === 'connected' && blank
  const reloadStream = () => {
    endReopen(null)
    setState({ kind: 'connecting' })
    setAttempt((a) => a + 1)
  }
  const openBrowser = () => {
    if (disconnected) {
      setState({ kind: 'connecting' })
      setAttempt((a) => a + 1)
    } else if (noWindow) {
      if (reopenPending.current) return
      reopenPending.current = true
      setReopening(true)
      setReopenError(null)
      reopenTimer.current = setTimeout(
        () =>
          endReopen(
            "The browser opened but isn't showing. Reload it, or click the icon to try again."
          ),
        REOPEN_TIMEOUT_MS
      )
      // the box never refits the new tab onto the screen by itself
      const fit = () => clientRef.current?.refit?.()
      const open = (url: string) => {
        clearRefits()
        refitTimers.current = REOPEN_REFIT_MS.map((ms) => setTimeout(fit, ms))
        return openStream({ kind: 'vnc', url })
      }
      open(REOPEN_URL)
        .catch((e) => {
          if (!/http\(s\) urls/.test((e as Error).message)) throw e
          return open(REOPEN_FALLBACK_URL)
        })
        .then(fit)
        .catch((e) => {
          const message = (e as Error).message
          if (reopenPending.current && !UNANSWERED_REOPEN.test(message))
            endReopen(`Couldn't open the browser: ${message}`)
        })
    } else clientRef.current?.focus()
  }
  useEffect(() => {
    if (noWindow || !refitPending.current) return
    refitPending.current = false
    clientRef.current?.refit?.()
  }, [noWindow])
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
      // shown again while reopening, so a window wrongly taken for closed
      // (a black page in fullscreen) comes back on the first click
      closed={disconnected || (noWindow && !reopening)}
      opening={noWindow && reopening}
      onOpen={openBrowser}
      note={
        state.kind === 'disconnected' && state.error ? (
          <CaptionP $color="text-light">
            Couldn't reach the box's browser: {state.error}
          </CaptionP>
        ) : reopenError ? (
          <ReopenErrorSC>
            <CaptionP $color="text-light">{reopenError}</CaptionP>
            {/* a new stream fits the box's windows to the screen, as a page refresh does */}
            <Button
              small
              floating
              onClick={reloadStream}
            >
              Reload browser
            </Button>
          </ReopenErrorSC>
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
            <LoadingLabel>Starting the box's browser</LoadingLabel>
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

// film grain over the beam; a tiled svg, painted once and repeated
const wallpaperGrain = `url("data:image/svg+xml;utf8,${encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" width="140" height="140"><filter id="n"><feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="3" stitchTiles="stitch"/></filter><rect width="100%" height="100%" filter="url(#n)"/></svg>`
)}")`

const ViewSC = styled.div(({ theme }) => {
  const dark = theme.mode === 'dark'
  const b = theme.colors.blue
  // dark is one beam into black; light is a pale sky with a few soft clouds
  const field = dark ? '#05060a' : b[50]
  const paper = theme.colors['fill-zero']
  const beam = dark
    ? [
        `linear-gradient(180deg, ${field} 0%, transparent 42%)`,
        `linear-gradient(90deg, ${field} 0%, transparent 28%)`,
        `radial-gradient(95% 85% at 100% 100%, ${b[400]} 0%, ${b[600]} 20%, ${b[800]} 40%, transparent 72%)`,
        `radial-gradient(60% 50% at 72% 78%, ${b[700]} 0%, transparent 62%)`,
      ]
    : [
        `radial-gradient(48% 42% at 24% 36%, ${b[200]} 0%, transparent 72%)`,
        `radial-gradient(46% 40% at 74% 68%, ${b[100]} 0%, transparent 74%)`,
        `radial-gradient(36% 32% at 30% 78%, ${paper} 0%, transparent 70%)`,
        `radial-gradient(40% 34% at 78% 22%, ${paper} 0%, transparent 72%)`,
      ]
  return {
    position: 'relative',
    display: 'flex',
    flexDirection: 'column',
    flex: 1,
    minHeight: 0,
    minWidth: 0,
    backgroundColor: field,
    backgroundImage: beam.join(', '),
    boxShadow: dark ? 'inset 0 0 140px #000' : 'none',
    '&::before': {
      content: '""',
      position: 'absolute',
      inset: 0,
      pointerEvents: 'none',
      opacity: dark ? 0.5 : 0.22,
      backgroundImage: wallpaperGrain,
      backgroundSize: '140px 140px',
    },
  }
})

const ToolbarSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  minWidth: 0,
}))

const StageSC = styled.div(({ theme }) => ({
  position: 'relative',
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  flex: 1,
  minHeight: 0,
  minWidth: 0,
  padding: '36px 32px 20px',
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

const DockSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
})

const DockButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  display: 'flex',
  borderRadius: '50%',
  transition: 'transform 0.15s ease',
  '&:hover': { transform: 'scale(1.08)' },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

// window chrome, larger than the control radii
const windowRadius = 10

// the box's browser is a 1280-wide session; keep the window near that so the backdrop stays visible
const windowMaxWidth = 1120

const WindowSC = styled.div<{ $hidden?: boolean }>(({ theme, $hidden }) => ({
  position: 'relative',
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

const OpeningSC = styled.div({
  position: 'absolute',
  inset: 0,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  pointerEvents: 'none',
})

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

const ReopenErrorSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: theme.spacing.small,
  textAlign: 'center',
}))

const LoadingLabelSC = styled.span(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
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
