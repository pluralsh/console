import {
  Button,
  CheckRoundedIcon,
  Flex,
  FormField,
  GoogleLogoIcon,
  Input,
  Modal,
} from '@pluralsh/design-system'
import { Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import { createContext, useContext, useEffect, useRef, useState } from 'react'
import styled from 'styled-components'
import { DevboxAgentType } from 'generated/graphql'
import type { GoogleAccount } from './devboxCredentials'
import { DevboxAgentIcon } from './DevboxChips'
import { DevboxWorkspaceApi, devboxStreamSocketUrl } from './devboxWorkspaceApi'

// The header gets display metadata only. The consent URL and the one-time
// code stay inside the login panel for the active instance.
export const GoogleAccountContext = createContext<
  ((account: GoogleAccount | null) => void) | null
>(null)

const planNames = new Set([
  'Google AI Plus',
  'Google AI Pro',
  'Google AI Ultra',
  'Google AI Ultra Lite',
  'Google Workspace pay-as-you-go',
  'Google Workspace pay-as-you-go Starter',
  'Google Workspace pay-as-you-go Standard',
  'Team Standard',
  'Team Premium',
  'Google AI Ultra for Business',
  'Workspace Business Standard',
  'Antigravity Business pay-as-you-go',
  'Google Cloud Gemini Enterprise Standard',
  'Google Cloud Gemini Enterprise Plus',
  'Google Cloud Enterprise',
  'Google Cloud Standard',
  'Google Cloud Gemini Enterprise Ultra',
  'Free',
])
const knownPlan = (label: unknown): label is string =>
  typeof label === 'string' && planNames.has(label)

type Open = DevboxWorkspaceApi['openStream']
type LoginState =
  | { kind: 'checking' | 'signed_out' | 'starting' | 'verifying' }
  | { kind: 'signed_in'; refreshed?: boolean; plan?: string }
  | { kind: 'authorize'; url: string }
  | { kind: 'select_plan'; plans: string[] }
  | {
      kind: 'error' | 'unavailable'
      message: string
      restart?: boolean
      switchAccount?: boolean
    }

const failed = 'Could not verify Google sign-in. Try again with a new code.'
const statusFailed = 'Could not check Google sign-in on this devbox.'
const expired = 'Sign-in timed out. Start again with a new code.'

function verificationFailure(reason: unknown): LoginState {
  switch (reason) {
    case 'account_ineligible':
      return {
        kind: 'error',
        message: 'This Google account is not eligible for Antigravity.',
        restart: true,
        switchAccount: true,
      }
    case 'no_plan':
      return {
        kind: 'error',
        message:
          'Antigravity found no eligible plan. For Google Workspace, ask your admin to check Antigravity access and billing.',
        restart: true,
        switchAccount: true,
      }
    case 'unsupported_plan':
      return {
        kind: 'error',
        message: 'Console could not identify your Antigravity plan.',
        restart: true,
        switchAccount: true,
      }
    case 'verification_timeout':
    case 'plan_timeout':
      return { kind: 'error', message: expired, restart: true }
    case 'status_failed':
      return {
        kind: 'error',
        message:
          'Antigravity finished sign-in, but the devbox could not confirm it.',
      }
    case 'login_failed':
      return {
        kind: 'error',
        message:
          'Sign-in failed. Try a new code or another account. For Google Workspace, check Antigravity access with your admin.',
        restart: true,
      }
    default:
      return { kind: 'error', message: failed, restart: true }
  }
}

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
  function fail(
    message?: string,
    restart = phase !== 'opening' && phase !== 'authorize'
  ) {
    if (action === 'status') {
      finish({ kind: 'unavailable', message: statusFailed })
      return
    }
    finish({
      kind: 'error',
      message:
        message ??
        (phase === 'opening' ? 'Could not start Google sign-in.' : failed),
      restart,
    })
  }
  function timeout(ms: number) {
    clearTimeout(timer)
    timer = setTimeout(
      () => (phase === 'opening' ? fail() : fail(expired, true)),
      ms
    )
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
      ws.onerror = ws.onclose = () =>
        fail('Lost the connection to the devbox during Google sign-in.', false)
      ws.onmessage = ({ data }) => {
        if (finished) return
        try {
          const { state, url, plans, plan } = JSON.parse(data)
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
            plans.every(knownPlan) &&
            new Set(plans).size === plans.length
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
            finish({
              kind: 'signed_in',
              refreshed: action === 'start',
              plan: knownPlan(plan) ? plan : undefined,
            })
          } else if (state === 'signed_out' && action === 'status') {
            finish({ kind: state })
          } else if (state === 'status_failed' && action === 'status') {
            finish({ kind: 'unavailable', message: statusFailed })
          } else if (state === 'busy') {
            finish({
              kind: 'error',
              message:
                'Antigravity is busy. Finish the running task or the sign-in in another tab, then try again.',
            })
          } else if (
            phase === 'verifying' ||
            phase === 'confirming' ||
            phase === 'select_plan'
          ) {
            finish(verificationFailure(state))
          } else fail()
        } catch {
          fail()
        }
      }
    })
    .catch(() => fail())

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
  authError = false,
  launching = false
) {
  const [result, setState] = useState<LoginState>({ kind: 'checking' })
  const state: LoginState = open
    ? result
    : { kind: 'unavailable', message: statusFailed }
  // Drop the previous owner's status and dialog before rendering another box.
  const [scope, setScope] = useState(instanceId)
  if (scope !== instanceId) {
    setScope(instanceId)
    setState({ kind: 'checking' })
  } else if (!authError && state.kind === 'signed_in' && state.refreshed) {
    setState({ kind: 'signed_in', plan: state.plan })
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

  const updateAccount = useContext(GoogleAccountContext)
  const signedIn = state.kind === 'signed_in'
  const connected = signedIn && (!authError || state.refreshed)
  const plan = connected ? state.plan : undefined
  const status = accountStatus(state.kind, !!connected)
  useEffect(() => {
    if (!instanceId || !updateAccount) return
    updateAccount({ instanceId, status, plan })
    return () => updateAccount(null)
  }, [instanceId, status, plan, updateAccount])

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
  const error =
    state.kind === 'error' || state.kind === 'unavailable' ? state : null
  const panel =
    connected && !launching ? null : (
      <LoginRowSC>
        <LoginDetailSC>
          {connected ? (
            <CheckRoundedIcon
              size={16}
              color="icon-success"
            />
          ) : (
            <DevboxAgentIcon
              agent={DevboxAgentType.Agy}
              size={16}
            />
          )}
          <div>
            <Body2BoldP>Antigravity CLI</Body2BoldP>
            {error ? (
              <CaptionP
                role="alert"
                $color="text-danger-light"
              >
                {error.message}
              </CaptionP>
            ) : (
              <CaptionP
                role="status"
                $color="text-light"
              >
                {connected
                  ? 'Signed in with Google'
                  : signedIn
                    ? 'Check your Google account and model access.'
                    : loginHint(state.kind)}
              </CaptionP>
            )}
          </div>
        </LoginDetailSC>
        {error ? (
          <Button
            small
            secondary
            startIcon={
              error.switchAccount ? (
                <GoogleLogoIcon
                  fullColor
                  size={16}
                />
              ) : undefined
            }
            onClick={error.restart ? start : check}
          >
            {error.switchAccount
              ? 'Switch account'
              : error.restart
                ? 'Try again'
                : 'Check again'}
          </Button>
        ) : (
          !connected &&
          state.kind !== 'checking' && (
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
          )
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
      </LoginRowSC>
    )
  // Older daemons have no sign-in stream. The agent still validates login on
  // every prompt, so a failed status probe needn't lock out an existing login.
  return { blocked: !signedIn && state.kind !== 'unavailable', panel }
}

function accountStatus(
  kind: LoginState['kind'],
  connected: boolean
): GoogleAccount['status'] {
  switch (kind) {
    case 'signed_out':
    case 'checking':
      return kind
    case 'signed_in':
      return connected ? 'signed_in' : 'unknown'
    case 'unavailable':
    case 'error':
      return 'unknown'
    default:
      return 'signing_in'
  }
}

function loginHint(kind: LoginState['kind']) {
  switch (kind) {
    case 'checking':
      return 'Checking Google sign-in…'
    case 'starting':
      return 'Starting Google sign-in…'
    case 'verifying':
      return 'Verifying Google sign-in…'
    case 'authorize':
      return 'Enter the code from Google.'
    case 'select_plan':
      return 'Choose a plan to continue.'
    default:
      return 'Sign in to start a session.'
  }
}

const LoginRowSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  flexWrap: 'wrap',
  '& > button': { marginLeft: 'auto' },
  padding: theme.spacing.medium,
  borderTop: theme.borders['fill-one'],
}))

const LoginDetailSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  flex: '1 1 200px',
  minWidth: 0,
  '& > svg': { flexShrink: 0 },
}))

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
          Sign in with your personal or Google Workspace account in a new tab.
          Paste the one-time code from Google here.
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
