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

/**
 * The plans the given sessions of an instance have written (a thread's own and
 * its subagents'), newest touched first; a plan several of them touched once.
 */
export function useDevboxPlans(
  instanceId: Nullable<string>,
  sessionIds: Nullable<string>[]
): DevboxPlan[] {
  // the snapshot only changes when plans are published
  const published = useSyncExternalStore(subscribe, () => current)
  const key = sessionIds.filter(Boolean).join('|')
  if (!instanceId || published.instanceId !== instanceId) return NONE
  return plansForSessions(published.sessions, key)
}

function plansForSessions(sessions: SessionPlans, key: string) {
  const lists = (key ? key.split('|') : [])
    .map((id) => sessions[id])
    .filter((plans): plans is DevboxPlan[] => !!plans?.length)
  if (lists.length === 0) return NONE
  if (lists.length === 1) return lists[0]
  const byPath = new Map<string, DevboxPlan>()
  for (const plan of lists.flat()) {
    const prev = byPath.get(plan.path)
    if (!prev || (plan.updatedAt ?? '') > (prev.updatedAt ?? ''))
      byPath.set(plan.path, plan)
  }
  return [...byPath.values()].sort((a, b) =>
    (b.updatedAt ?? '').localeCompare(a.updatedAt ?? '')
  )
}
