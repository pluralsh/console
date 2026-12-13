import { useSyncExternalStore } from 'react'
import { DevboxPlan } from './devboxPlans'

// The plans of every session of the open instance. The workspace derives them
// from its timeline and publishes them here, because the side panel and rail
// render outside the workspace's React tree.
type SessionPlans = Record<string, DevboxPlan[]>

const NONE: DevboxPlan[] = []

let current: { instanceId: Nullable<string>; sessions: SessionPlans } = {
  instanceId: null,
  sessions: {},
}
const listeners = new Set<() => void>()

const samePlans = (a: DevboxPlan[], b: DevboxPlan[]) =>
  a.length === b.length &&
  a.every(
    (p, i) =>
      p.path === b[i].path &&
      p.title === b[i].title &&
      p.updatedAt === b[i].updatedAt
  )

export function publishDevboxPlans(
  instanceId: Nullable<string>,
  sessions: SessionPlans
) {
  const prev = current.sessions
  // keep the previous arrays where nothing changed, so subscribers stay still
  const next: SessionPlans = {}
  let changed = current.instanceId !== instanceId
  for (const [id, plans] of Object.entries(sessions)) {
    next[id] = prev[id] && samePlans(prev[id], plans) ? prev[id] : plans
    if (next[id] !== prev[id]) changed = true
  }
  if (Object.keys(prev).length !== Object.keys(next).length) changed = true
  if (!changed) return
  current = { instanceId, sessions: next }
  listeners.forEach((l) => l())
}

const subscribe = (listener: () => void) => {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

/** The plans one session of an instance has written, newest first. */
export function useDevboxPlans(
  instanceId: Nullable<string>,
  sessionId: Nullable<string>
): DevboxPlan[] {
  return useSyncExternalStore(subscribe, () =>
    instanceId && sessionId && current.instanceId === instanceId
      ? (current.sessions[sessionId] ?? NONE)
      : NONE
  )
}
