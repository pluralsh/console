// the thread last open in each devbox instance, so coming back to one (from
// the list, the breadcrumb or launch) returns to it
const KEY = 'plural-devbox-last-thread'
const MAX_INSTANCES = 100

type Stored = Record<string, { threadId: string; at: number }>

function read(): Stored {
  try {
    const parsed = JSON.parse(localStorage.getItem(KEY) ?? '{}')
    return parsed && typeof parsed === 'object' ? parsed : {}
  } catch {
    return {}
  }
}

export function lastDevboxThread(instanceId: Nullable<string>) {
  if (!instanceId) return null
  const threadId = read()[instanceId]?.threadId
  return typeof threadId === 'string' ? threadId : null
}

export function rememberDevboxThread(instanceId: string, threadId: string) {
  try {
    const stored = read()
    if (stored[instanceId]?.threadId === threadId) return
    stored[instanceId] = { threadId, at: Date.now() }
    // the instances visited most recently
    const kept = Object.entries(stored)
      .filter(([, v]) => typeof v?.threadId === 'string')
      .toSorted(([, a], [, b]) => (b.at ?? 0) - (a.at ?? 0))
      .slice(0, MAX_INSTANCES)
    localStorage.setItem(KEY, JSON.stringify(Object.fromEntries(kept)))
  } catch {
    // storage full or unavailable: opening the latest thread is fine
  }
}
