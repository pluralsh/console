import {
  type PropsWithChildren,
  type ReactNode,
  createContext,
  isValidElement,
  useContext,
  useEffect,
  useState,
} from 'react'
import { isEqualWith } from 'lodash-es'

export type BreadcrumbBase = {
  url?: string
  key?: string
}

export type BreadcrumbsContextT = {
  breadcrumbs: Breadcrumb[]
  setBreadcrumbs: (crumbs: Breadcrumb[]) => void
}

export type Breadcrumb = BreadcrumbBase &
  (
    | {
        label: Exclude<ReactNode, string>
        textValue: string
      }
    | {
        label: string
        textValue?: string
      }
  )

export const BreadcrumbsContext = createContext<BreadcrumbsContextT | null>(
  null
)

// JSX labels can be recreated on each render. Compare their public inputs,
// skipping React's internal owner and debug fields.
function compareLabels(a: unknown, b: unknown): boolean | undefined {
  if (!isValidElement(a) || !isValidElement(b)) return undefined

  return (
    a.type === b.type &&
    a.key === b.key &&
    isEqualWith(a.props, b.props, compareLabels)
  )
}

export function BreadcrumbsProvider({
  children,
  breadcrumbsTransform,
}: PropsWithChildren<{
  breadcrumbsTransform?: (breadcrumbs: Breadcrumb[]) => Breadcrumb[]
}>) {
  const [breadcrumbs, setTrail] = useState<Breadcrumb[]>([])

  // Pages that publish breadcrumbs also consume the context. Reusing an
  // equivalent trail prevents their own updates from triggering a render loop.
  const setBreadcrumbs = (next: Breadcrumb[]) =>
    setTrail((previous) =>
      isEqualWith(previous, next, compareLabels) ? previous : next
    )

  const contextVal = {
    breadcrumbs:
      typeof breadcrumbsTransform === 'function'
        ? breadcrumbsTransform(breadcrumbs)
        : breadcrumbs,

    setBreadcrumbs,
  }

  return (
    <BreadcrumbsContext.Provider value={contextVal}>
      {children}
    </BreadcrumbsContext.Provider>
  )
}

export function useBreadcrumbs() {
  const ctx = useContext(BreadcrumbsContext)

  if (!ctx) {
    throw Error('useBreadcrumbs() must be used inside a <BreadcrumbProvider>')
  }

  return ctx
}

export function useSetBreadcrumbs(breadcrumbs?: Breadcrumb[]) {
  const ctx = useContext(BreadcrumbsContext)
  const setBreadcrumbs = ctx?.setBreadcrumbs

  useEffect(() => {
    if (setBreadcrumbs && Array.isArray(breadcrumbs)) {
      setBreadcrumbs(breadcrumbs)
    }
  }, [breadcrumbs, setBreadcrumbs])

  if (!ctx) {
    throw Error(
      'useSetBreadcrumbs() must be used inside a <BreadcrumbProvider>'
    )
  }

  return ctx
}
