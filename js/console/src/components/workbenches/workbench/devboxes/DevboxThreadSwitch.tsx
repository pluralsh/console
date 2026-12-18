import { ProgressBar } from '@pluralsh/design-system'
import {
  createContext,
  ReactNode,
  use,
  useCallback,
  useLayoutEffect,
  useRef,
  useState,
} from 'react'
import { useSearchParams } from 'react-router-dom'
import { WORKBENCH_DEVBOX_THREAD_QUERY_PARAM } from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'

// React Router applies every navigation in a transition, so opening another
// thread keeps the old one on screen, sidebar highlight and all, until the new
// one has rendered: with nothing else to go on, a slow switch looked like a
// click that did nothing. The thread being opened is held here, outside the
// router, so the sidebar and the conversation can show the switch at once.
//
// The provider takes the page as children and only its consumers re-render on
// a switch, not the (expensive) conversation being switched away from.

type Pending = { id: string; from: Nullable<string> }

const PendingContext = createContext<Nullable<string>>(null)
const BeginContext = createContext<(id: string) => void>(() => {})

export function DevboxThreadSwitchProvider({
  children,
}: {
  children: ReactNode
}) {
  const [params] = useSearchParams()
  const current = params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
  const currentRef = useRef(current)
  useLayoutEffect(() => {
    currentRef.current = current
  })
  const [pending, setPending] = useState<Nullable<Pending>>(null)

  // the switch is over once the URL moves: to the thread asked for, or, if
  // something else navigated meanwhile, anywhere else
  if (pending && (pending.id === current || pending.from !== current))
    setPending(null)

  const begin = useCallback(
    (id: string) => setPending({ id, from: currentRef.current }),
    []
  )

  return (
    <BeginContext value={begin}>
      <PendingContext value={pending?.id ?? null}>{children}</PendingContext>
    </BeginContext>
  )
}

// the thread being opened, until it's on screen
export const useDevboxThreadSwitching = () => use(PendingContext)

// call as a thread is opened, alongside the navigation to it; stable, so
// calling components don't re-render on a switch
export const useBeginDevboxThreadSwitch = () => use(BeginContext)

// over the conversation while another thread opens: a progress bar at once,
// and the old thread dimmed if the new one takes a moment
export function DevboxThreadSwitchIndicator() {
  if (!useDevboxThreadSwitching()) return null
  return (
    <OverlaySC
      role="progressbar"
      aria-label="Opening session"
    >
      <ProgressBar
        mode="indeterminate"
        height={2}
      />
    </OverlaySC>
  )
}

const OverlaySC = styled.div(({ theme }) => ({
  position: 'absolute',
  inset: 0,
  zIndex: 1,
  pointerEvents: 'none',
  '@keyframes devbox-thread-switch-dim': {
    from: { opacity: 0 },
    to: { opacity: 0.5 },
  },
  '&::after': {
    content: '""',
    position: 'absolute',
    inset: 0,
    backgroundColor: theme.colors['fill-zero'],
    opacity: 0,
    // a quick switch shouldn't flash
    animation: 'devbox-thread-switch-dim 0.2s ease-out 0.15s forwards',
  },
  '& > *': { position: 'relative', zIndex: 1 },
}))
