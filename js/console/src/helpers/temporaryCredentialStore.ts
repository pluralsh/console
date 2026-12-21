// Temporary (just in time) kubernetes credentials the user opted to use in the dashboard, by cluster id.
//
// Kept in memory only, on purpose: a reload goes back to the user's own identity. While one is set and unexpired,
// the dashboard's KAS requests for that cluster authenticate with it instead of the user's session (see axios.ts).

export type TemporaryClusterCredential = {
  clusterId: string
  clusterName?: Nullable<string>
  token: string
  expiresAt: number
  requestId: string
  groupName: string
}

type ChangeListener = (clusterId: string) => void

const credentials = new Map<string, TemporaryClusterCredential>()
const expiryTimers = new Map<string, ReturnType<typeof setTimeout>>()
const snapshotListeners = new Set<() => void>()
const changeListeners = new Set<ChangeListener>()
let snapshot: readonly TemporaryClusterCredential[] = []

function notify(clusterId: string) {
  snapshot = Array.from(credentials.values())
  snapshotListeners.forEach((listener) => listener())
  changeListeners.forEach((listener) => listener(clusterId))
}

function clearTimer(clusterId: string) {
  const timer = expiryTimers.get(clusterId)

  if (timer) clearTimeout(timer)
  expiryTimers.delete(clusterId)
}

export function setTemporaryClusterCredential(
  credential: Omit<TemporaryClusterCredential, 'expiresAt'> & {
    expiresAt: string | number | Date
  }
) {
  const expiresAt = new Date(credential.expiresAt).getTime()

  if (Number.isNaN(expiresAt) || expiresAt <= Date.now()) return

  const { clusterId } = credential

  clearTimer(clusterId)
  credentials.set(clusterId, { ...credential, expiresAt })
  expiryTimers.set(
    clusterId,
    setTimeout(
      () => clearTemporaryClusterCredential(clusterId),
      expiresAt - Date.now()
    )
  )
  notify(clusterId)
}

export function clearTemporaryClusterCredential(clusterId: string) {
  clearTimer(clusterId)
  if (credentials.delete(clusterId)) notify(clusterId)
}

export function clearAllTemporaryClusterCredentials() {
  Array.from(credentials.keys()).forEach(clearTemporaryClusterCredential)
}

export function getTemporaryClusterCredential(
  clusterId: Nullable<string>,
  now = Date.now()
): TemporaryClusterCredential | undefined {
  if (!clusterId) return undefined
  const credential = credentials.get(clusterId)

  if (credential && credential.expiresAt <= now) {
    // the timer may not have fired yet, eg in a throttled background tab
    clearTemporaryClusterCredential(clusterId)

    return undefined
  }

  return credential
}

// the token KAS requests for `clusterId` should carry: the temporary credential while it's in use, else the user's
export function kasToken(
  clusterId: string,
  fetchToken: () => Nullable<string>,
  now = Date.now()
) {
  return getTemporaryClusterCredential(clusterId, now)?.token ?? fetchToken()
}

export function kasAuthorization(
  clusterId: string,
  fetchToken: () => Nullable<string>,
  now = Date.now()
) {
  return `Bearer plrl:${clusterId}:${kasToken(clusterId, fetchToken, now)}`
}

// for useSyncExternalStore
export function subscribeTemporaryClusterCredentials(listener: () => void) {
  snapshotListeners.add(listener)

  return () => {
    snapshotListeners.delete(listener)
  }
}

export function getTemporaryClusterCredentialsSnapshot() {
  return snapshot
}

// called with the cluster id whenever the credential used for it changes, either way
export function onTemporaryClusterCredentialChange(listener: ChangeListener) {
  changeListeners.add(listener)

  return () => {
    changeListeners.delete(listener)
  }
}
