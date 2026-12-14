import { useEffect, useRef, useState } from 'react'

const SETTLE_MS = 15_000
const MAX_WAIT_MS = 60_000

const sameOrder = (a: string[], b: string[]) =>
  a.length === b.length && a.every((id, i) => id === b[i])

// what's shown for a desired order: items that arrived go on top, the rest
// keep their places
function reconcile(shown: string[], desired: string[]) {
  const had = new Set(shown)
  const want = new Set(desired)
  return [
    ...desired.filter((id) => !had.has(id)),
    ...shown.filter((id) => want.has(id)),
  ]
}

// Keeps a list that's sorted by something that changes often (last activity)
// from jumping around. Items arriving and leaving show at once, but a new
// order is only applied once it has held still for `settleMs`, or has waited
// `maxWaitMs`, so two items that keep trading places stay where they are.
// The items themselves are always current, only their order lags.
export function useStableOrder<T extends { id: string }>(
  items: T[],
  { settleMs = SETTLE_MS, maxWaitMs = MAX_WAIT_MS } = {}
): T[] {
  const desired = items.map((i) => i.id)
  const [order, setOrder] = useState(desired)
  const shown = reconcile(order, desired)
  const stale = !sameOrder(shown, desired)
  const desiredKey = desired.join('\n')
  const staleSince = useRef<number | null>(null)

  // keep what's shown as the base for the next render, so an arrival stays
  // where it landed
  if (!sameOrder(order, shown)) setOrder(shown)

  useEffect(() => {
    if (!stale) {
      staleSince.current = null
      return
    }
    const now = Date.now()
    if (staleSince.current === null) staleSince.current = now
    const wait = Math.min(
      settleMs,
      Math.max(0, staleSince.current + maxWaitMs - now)
    )
    const timer = setTimeout(() => {
      staleSince.current = null
      setOrder(desiredKey ? desiredKey.split('\n') : [])
    }, wait)
    return () => clearTimeout(timer)
  }, [stale, desiredKey, settleMs, maxWaitMs])

  const byId = new Map(items.map((i) => [i.id, i]))
  return shown.map((id) => byId.get(id)).filter((i): i is T => !!i)
}
