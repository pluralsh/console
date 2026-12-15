import {
  createContext,
  type PropsWithChildren,
  useContext,
  useSyncExternalStore,
} from 'react'

const subscribeToResize = (onChange: () => void) => {
  window.addEventListener('resize', onChange)

  return () => window.removeEventListener('resize', onChange)
}

type Breakpoint =
  | ''
  | 'md'
  | 'twoColumn'
  | 'fullHeader'
  | 'threeColumn'
  | 'maxWidth'

export const breakpoints: Record<Breakpoint, number> = {
  '': 0,
  md: 720,
  twoColumn: 1000,
  fullHeader: 1000,
  threeColumn: 1280,
  maxWidth: 1588,
}

export const mqs = Object.fromEntries(
  Object.entries(breakpoints).map(([key, val]) => [
    key,
    `@media screen and (min-width: ${val}px)`,
  ])
) as Record<Breakpoint, string>

export const BreakpointContext = createContext<Breakpoint>('')

export function BreakpointProvider({ children }: PropsWithChildren) {
  const windowWidth = useSyncExternalStore(
    subscribeToResize,
    () => window.innerWidth,
    () => 0
  )
  let val: Breakpoint = ''

  for (const [name, width] of Object.entries(breakpoints)) {
    if (windowWidth > width) {
      val = name as Breakpoint
    }
  }

  return (
    <BreakpointContext.Provider value={val}>
      {children}
    </BreakpointContext.Provider>
  )
}

export function BreakpointIsGreaterOrEqual(a: Breakpoint, b: Breakpoint) {
  return breakpoints[a] >= breakpoints[b]
}

export function BreakpointIsLessThan(a: Breakpoint, b: Breakpoint) {
  return breakpoints[a] < breakpoints[b]
}

export const useBreakpoint = () => useContext(BreakpointContext)
