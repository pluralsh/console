import {
  Button,
  Flex,
  FormField,
  GoogleLogoIcon,
  Input,
  Modal,
} from '@pluralsh/design-system'
import { CaptionP } from 'components/utils/typography/Text'
import { useEffect, useRef, useState } from 'react'
import { DevboxWorkspaceApi, devboxStreamSocketUrl } from './devboxWorkspaceApi'

type Open = DevboxWorkspaceApi['openStream']
type LoginState =
  | { kind: 'checking' | 'signed_out' | 'starting' | 'verifying' }
  | { kind: 'signed_in'; refreshed?: boolean }
  | { kind: 'authorize'; url: string }
  | { kind: 'select_plan'; plans: string[] }
  | { kind: 'error' | 'unavailable'; message: string; restart?: boolean }

const failed = 'Could not verify Google sign-in. Please try again.'

// Keep the code out of Apollo, chat, shell history and terminal replay. A
// fresh ticket binds each attempt to one owner, instance and WebSocket.
function connect(
  open: NonNullable<Open>,
  action: 'status' | 'start',
  update: (state: LoginState) => void
) {
  let socket: WebSocket | undefined
  let finished = false
  let phase:
    | 'opening'
    | 'authorize'
    | 'verifying'
    | 'select_plan'
    | 'confirming' = 'opening'
  let timer: ReturnType<typeof setTimeout>
  function close() {
    if (finished) return
    finished = true
    clearTimeout(timer)
    socket?.close()
  }
  function finish(state: LoginState) {
    if (finished) return
    close()
    update(state)
  }
  function fail() {
    finish({
      kind: action === 'status' ? 'unavailable' : 'error',
      message: failed,
      restart:
        phase === 'verifying' ||
        phase === 'confirming' ||
        phase === 'select_plan',
    })
  }
  function timeout(ms: number) {
    clearTimeout(timer)
    timer = setTimeout(fail, ms)
  }

  timeout(30_000)
  open({ kind: 'agy_login' })
    .then((ticket) => {
      if (finished) return
      const endpoint = new URL(devboxStreamSocketUrl(ticket))
      if (
        endpoint.protocol !== 'wss:' &&
        !['localhost', '127.0.0.1', '[::1]'].includes(endpoint.hostname)
      )
        return fail()
      const ws = new WebSocket(endpoint.href)
      socket = ws
      ws.onopen = () => {
        if (!finished) ws.send(JSON.stringify({ action }))
      }
      ws.onerror = ws.onclose = fail
      ws.onmessage = ({ data }) => {
        if (finished) return
        try {
          const { state, url, plans } = JSON.parse(data)
          if (
            state === 'authorize' &&
            action === 'start' &&
            phase === 'opening'
          ) {
            const link = new URL(url)
            if (
              link.origin !== 'https://accounts.google.com' ||
              link.pathname !== '/o/oauth2/auth' ||
              link.username ||
              link.password ||
              link.hash ||
              link.searchParams.getAll('redirect_uri').length !== 1 ||
              link.searchParams.get('response_type') !== 'code' ||
              link.searchParams.get('code_challenge_method') !== 'S256' ||
              !link.searchParams.get('code_challenge') ||
              link.searchParams.get('redirect_uri') !==
                'https://antigravity.google/oauth-callback'
            ) {
              return fail()
            }
            phase = 'authorize'
            timeout(5 * 60_000)
            update({ kind: 'authorize', url: link.href })
          } else if (
            state === 'select_plan' &&
            phase === 'verifying' &&
            Array.isArray(plans) &&
            plans.length > 0 &&
            plans.length <= 10 &&
            plans.every(
              (label) =>
                typeof label === 'string' &&
                label.length > 0 &&
                label.length <= 64
            )
          ) {
            phase = 'select_plan'
            timeout(2 * 60_000)
            update({ kind: 'select_plan', plans })
          } else if (
            state === 'signed_in' &&
            (action === 'status' ||
              phase === 'verifying' ||
              phase === 'confirming')
          ) {
            finish({ kind: 'signed_in', refreshed: action === 'start' })
          } else if (state === 'signed_out' && action === 'status') {
            finish({ kind: state })
          } else if (state === 'unsupported_plan' && phase === 'verifying') {
            finish({
              kind: 'error',
              message:
                'Console could not identify your Antigravity plan. Try another Google account.',
              restart: true,
            })
          } else if (state === 'busy') {
            finish({
              kind: 'error',
              message:
                'Antigravity is busy. Finish the running task or the sign-in in another tab, then try again.',
            })
          } else fail()
        } catch {
          fail()
        }
      }
    })
    .catch(fail)

  function send(value: { code: string } | { plan: number }) {
    if (finished || phase !== ('code' in value ? 'authorize' : 'select_plan'))
      return
    if (socket?.readyState !== WebSocket.OPEN) return fail()
    phase = 'code' in value ? 'verifying' : 'confirming'
    timeout(45_000)
    update({ kind: 'verifying' })
    try {
      socket.send(JSON.stringify(value))
    } catch {
      fail()
    }
  }
  return { close, send }
}

export function useDevboxGoogleLogin(
  instanceId: Nullable<string>,
  open: Open,
  authError = false
) {
  const [result, setState] = useState<LoginState>({ kind: 'checking' })
  const state: LoginState = open
    ? result
    : { kind: 'unavailable', message: failed }
  // Drop the previous owner's status and dialog before rendering another box.
  const [scope, setScope] = useState(instanceId)
  if (scope !== instanceId) {
    setScope(instanceId)
    setState({ kind: 'checking' })
  } else if (!authError && state.kind === 'signed_in' && state.refreshed) {
    setState({ kind: 'signed_in' })
  }
  const attempt = useRef<ReturnType<typeof connect> | null>(null)
  const [retry, setRetry] = useState(0)
  // A transcript update can clear the previous warning while the user is
  // entering a code. It must not close that socket or restart the dialog.
  useEffect(() => {
    if (!instanceId || !open) return
    attempt.current = connect(open, 'status', setState)
    return () => {
      attempt.current?.close()
      attempt.current = null
    }
  }, [instanceId, open, retry])

  if (!instanceId) return { blocked: false, panel: null }

  const check = () => {
    attempt.current?.close()
    setState({ kind: 'checking' })
    setRetry((n) => n + 1)
  }
  const busy = state.kind === 'starting' || state.kind === 'verifying'
  const start = () => {
    if (!open) return
    attempt.current?.close()
    setState({ kind: 'starting' })
    attempt.current = connect(open, 'start', setState)
  }
  const signedIn = state.kind === 'signed_in'
  const panel =
    signedIn && (!authError || state.refreshed) ? null : (
      <Flex
        align="center"
        gap="small"
      >
        {state.kind === 'checking' ? (
          <CaptionP $color="text-light">Checking Google sign-in…</CaptionP>
        ) : state.kind === 'error' || state.kind === 'unavailable' ? (
          <>
            <CaptionP role="alert">{state.message}</CaptionP>
            <Button
              small
              secondary
              onClick={state.restart ? start : check}
            >
              {state.restart ? 'Try again' : 'Check again'}
            </Button>
          </>
        ) : (
          <>
            {signedIn && (
              <CaptionP $color="text-light">
                Check your Google account and model access.
              </CaptionP>
            )}
            <Button
              small
              secondary
              startIcon={
                <GoogleLogoIcon
                  fullColor
                  size={16}
                />
              }
              onClick={start}
              loading={busy}
              disabled={
                busy ||
                state.kind === 'authorize' ||
                state.kind === 'select_plan'
              }
            >
              {signedIn ? 'Sign in again' : 'Sign in with Google'}
            </Button>
          </>
        )}
        {state.kind === 'authorize' && (
          <GoogleCodeDialog
            url={state.url}
            cancel={check}
            submit={(code) => attempt.current?.send({ code })}
          />
        )}
        {state.kind === 'select_plan' && (
          <Modal
            open
            onClose={check}
            header="Choose your Antigravity plan"
            actions={
              <Button
                secondary
                onClick={check}
              >
                Cancel
              </Button>
            }
          >
            <Flex
              direction="column"
              gap="small"
            >
              <CaptionP>
                Choose which Google plan to use on this devbox.
              </CaptionP>
              {state.plans.map((label, index) => {
                const plan = index + 1
                return (
                  <Button
                    key={plan}
                    secondary
                    onClick={() => attempt.current?.send({ plan })}
                  >
                    {label}
                  </Button>
                )
              })}
            </Flex>
          </Modal>
        )}
      </Flex>
    )
  // Older daemons have no sign-in stream. The agent still validates login on
  // every prompt, so a failed status probe needn't lock out an existing login.
  return { blocked: !signedIn && state.kind !== 'unavailable', panel }
}

function GoogleCodeDialog({
  url,
  cancel,
  submit,
}: {
  url: string
  cancel: () => void
  submit: (code: string) => void
}) {
  const [code, setCode] = useState('')
  const valid = /^[!-~]{1,2048}$/.test(code.trim())
  const confirm = () => {
    if (valid) {
      setCode('')
      submit(code.trim())
    }
  }
  return (
    <Modal
      open
      onClose={cancel}
      header="Sign in to Antigravity CLI"
      actions={
        <Flex gap="small">
          <Button
            secondary
            onClick={cancel}
          >
            Cancel
          </Button>
          <Button
            disabled={!valid}
            onClick={confirm}
          >
            Verify code
          </Button>
        </Flex>
      }
    >
      <Flex
        direction="column"
        gap="medium"
      >
        <CaptionP>
          Sign in with your personal Google account in a new tab. Copy the
          one-time code Google gives you and paste it here.
        </CaptionP>
        <Button
          as="a"
          href={url}
          target="_blank"
          rel="noopener noreferrer"
          secondary
        >
          Continue to Google
        </Button>
        <FormField label="One-time code">
          <Input
            value={code}
            onChange={(e) => setCode(e.currentTarget.value)}
            inputProps={{
              type: 'password',
              autoComplete: 'off',
              maxLength: 2048,
              spellCheck: false,
              'aria-label': 'One-time code',
              onKeyDown: (e) => {
                if (e.key === 'Enter') {
                  e.preventDefault()
                  confirm()
                }
              },
            }}
          />
        </FormField>
        <CaptionP $color="text-light">
          This signs you in only on this devbox. The request expires after five
          minutes.
        </CaptionP>
      </Flex>
    </Modal>
  )
}
