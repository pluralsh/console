// the devbox instance (and thread) last open in each workbench, so leaving the devbox pages and coming back to the
// devboxes tab returns to it rather than to whichever instance was started last
export type DevboxLastInstance = {
  instanceId: string
  threadId?: Nullable<string>
}

const key = (workbenchId: string) =>
  `plural-devbox-last-instance:${workbenchId}`

export function lastDevboxInstance(
  workbenchId: Nullable<string>
): Nullable<DevboxLastInstance> {
  if (!workbenchId) return null
  try {
    const stored = JSON.parse(localStorage.getItem(key(workbenchId)) ?? 'null')
    return stored && typeof stored.instanceId === 'string'
      ? {
          instanceId: stored.instanceId,
          threadId:
            typeof stored.threadId === 'string' ? stored.threadId : null,
        }
      : null
  } catch {
    return null
  }
}

export function rememberDevboxInstance(
  workbenchId: Nullable<string>,
  last: DevboxLastInstance
) {
  if (!workbenchId || !last.instanceId) return
  try {
    localStorage.setItem(key(workbenchId), JSON.stringify(last))
  } catch {
    // storage full or unavailable: returning to the latest instance is fine
  }
}

export function forgetDevboxInstance(workbenchId: Nullable<string>) {
  if (!workbenchId) return
  try {
    localStorage.removeItem(key(workbenchId))
  } catch {
    // nothing to forget
  }
}
