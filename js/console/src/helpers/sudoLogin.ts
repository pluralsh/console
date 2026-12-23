// The browser side of a sudo login: it reuses the normal OIDC callback (/oauth/callback, the only one identity
// providers allow), so the callback page needs to tell a sudo login apart from a normal one. Before sending the user
// to their identity provider we save the login's `state` (parsed from sudoLoginInfo's oidcUri); the callback page
// finishes a sudo login, rather than logging in, only when the `state` it gets back is one we saved.
//
// Pending states go in localStorage, not sessionStorage: identity providers often send
// Cross-Origin-Opener-Policy headers, which put the popup in a fresh browsing context that sees neither the
// opener's sessionStorage nor `window.opener`. For the same reason the token is handed back over both
// `window.opener.postMessage` and a BroadcastChannel; both are same-origin only.

import { SudoToken } from './sudo'

export const SUDO_REDIRECT_PATH = '/oauth/callback'

const PENDING_KEY = 'plural-sudo-pending'
const CHANNEL = 'plural-sudo'
const MESSAGE_TYPE = 'plural-sudo'
// matches how long the server keeps a sudo login's state
const PENDING_TTL_MS = 10 * 60 * 1000

export type SudoLoginMode = 'popup' | 'redirect'

export type PendingSudoLogin = {
  mode: SudoLoginMode
  // where a redirect login returns to
  returnTo?: string
  createdAt: number
}

export type SudoResult =
  | { state: string; token: string; expiresAt: string }
  | { state: string; error: string }

export type SudoMessage = SudoResult & { type: typeof MESSAGE_TYPE }

export function stateFromOidcUri(oidcUri: string): string | null {
  try {
    return new URL(oidcUri).searchParams.get('state')
  } catch {
    return null
  }
}

function readPending(now = Date.now()): Record<string, PendingSudoLogin> {
  try {
    const parsed = JSON.parse(localStorage.getItem(PENDING_KEY) ?? '{}')
    if (!parsed || typeof parsed !== 'object') return {}

    return Object.fromEntries(
      Object.entries(parsed as Record<string, PendingSudoLogin>).filter(
        ([, login]) => now - (login?.createdAt ?? 0) < PENDING_TTL_MS
      )
    )
  } catch {
    return {}
  }
}

function writePending(pending: Record<string, PendingSudoLogin>) {
  if (Object.keys(pending).length === 0) localStorage.removeItem(PENDING_KEY)
  else localStorage.setItem(PENDING_KEY, JSON.stringify(pending))
}

export function savePendingSudoLogin(
  state: string,
  login: Omit<PendingSudoLogin, 'createdAt'>
) {
  writePending({
    ...readPending(),
    [state]: { ...login, createdAt: Date.now() },
  })
}

export function getPendingSudoLogin(
  state: Nullable<string>
): PendingSudoLogin | undefined {
  return state ? readPending()[state] : undefined
}

export function removePendingSudoLogin(state: Nullable<string>) {
  if (!state) return
  const { [state]: _, ...rest } = readPending()

  writePending(rest)
}

// sends the outcome of a sudo login from the callback popup back to the page that opened it
export function postSudoResult(result: SudoResult) {
  const payload: SudoMessage = { type: MESSAGE_TYPE, ...result }

  try {
    if (window.opener && !window.opener.closed)
      window.opener.postMessage(payload, window.location.origin)
  } catch {
    // the opener navigated away or is cross origin, the channel below still reaches it
  }

  if (typeof BroadcastChannel !== 'undefined') {
    const channel = new BroadcastChannel(CHANNEL)

    channel.postMessage(payload)
    channel.close()
  }
}

function isSudoMessage(data: unknown, state: string): data is SudoMessage {
  return (
    !!data &&
    typeof data === 'object' &&
    (data as SudoMessage).type === MESSAGE_TYPE &&
    (data as SudoMessage).state === state
  )
}

export class SudoLoginError extends Error {}

// waits for the callback page to hand back the outcome of the sudo login started with `state`
export function waitForSudoResult(
  state: string,
  signal?: AbortSignal
): Promise<SudoToken> {
  return new Promise((resolve, reject) => {
    const channel =
      typeof BroadcastChannel !== 'undefined'
        ? new BroadcastChannel(CHANNEL)
        : null

    const cleanup = () => {
      window.removeEventListener('message', onWindowMessage)
      channel?.close()
      signal?.removeEventListener('abort', onAbort)
      removePendingSudoLogin(state)
    }

    const handle = (data: unknown) => {
      if (!isSudoMessage(data, state)) return
      cleanup()
      if ('error' in data) reject(new SudoLoginError(data.error))
      else
        resolve({
          token: data.token,
          expiresAt: new Date(data.expiresAt).getTime(),
        })
    }

    const onWindowMessage = (event: MessageEvent) => {
      if (event.origin !== window.location.origin) return
      handle(event.data)
    }

    const onAbort = () => {
      cleanup()
      reject(new SudoLoginError('Sudo login cancelled'))
    }

    window.addEventListener('message', onWindowMessage)
    if (channel) channel.onmessage = (event) => handle(event.data)
    signal?.addEventListener('abort', onAbort)
  })
}

export function openSudoPopup(oidcUri: string) {
  const width = 520
  const height = 720
  const left = window.screenX + Math.max(0, (window.outerWidth - width) / 2)
  const top = window.screenY + Math.max(0, (window.outerHeight - height) / 2)

  return window.open(
    oidcUri,
    'plural-sudo-login',
    `popup,width=${width},height=${height},left=${left},top=${top}`
  )
}
