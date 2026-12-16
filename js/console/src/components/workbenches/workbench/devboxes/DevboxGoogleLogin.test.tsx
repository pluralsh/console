import { styledThemeDark } from '@pluralsh/design-system'
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react'
import {
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  DevboxAgentType,
  DevboxAutonomy,
  DevboxProbeStatus,
  DevboxBillingMode,
} from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import { useDevboxGoogleLogin } from './DevboxGoogleLogin'

import { DevboxNewSession } from './DevboxNewSession'

vi.mock('./useStartDevboxThread', () => ({ useStartDevboxThread: () => ({}) }))
vi.mock('./DevboxComposer', () => ({
  DevboxComposer: () => <textarea aria-label="Prompt" />,
}))
vi.mock('./devboxWorkspaceApi', async (importOriginal) => ({
  ...(await importOriginal<typeof import('./devboxWorkspaceApi')>()),
  useDevboxWorkspaceApi: () => ({ openStream: open }),
}))

const consent =
  'https://accounts.google.com/o/oauth2/auth?redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&response_type=code&code_challenge_method=S256&code_challenge=fixture'
const ticket = { url: '/streams/fixture', token: 'fake' }
const open = vi.fn().mockResolvedValue(ticket)
const sockets: Socket[] = []

class Socket {
  static OPEN = 1
  readyState = Socket.OPEN
  send = vi.fn()
  close = vi.fn()
  onopen?: () => void
  onmessage?: (event: { data: string }) => void
  constructor(readonly url: string) {
    sockets.push(this)
    queueMicrotask(() => this.onopen?.())
  }
  reply(state: string, url?: string, plans?: string[]) {
    act(() => this.onmessage?.({ data: JSON.stringify({ state, url, plans }) }))
  }
}

function Box({ id, authError }: { id?: string; authError?: boolean }) {
  const { blocked, panel } = useDevboxGoogleLogin(id, open, authError)
  return (
    <ThemeProvider theme={styledThemeDark}>
      <div id={styledThemeDark.portals.default.id} />
      {panel}
      <button disabled={blocked}>Send</button>
    </ThemeProvider>
  )
}

async function socket(i: number, action: string) {
  await waitFor(() =>
    expect(sockets[i]?.send).toHaveBeenCalledWith(JSON.stringify({ action }))
  )
  return sockets[i]
}

async function start() {
  render(<Box id="personal" />)
  const status = await socket(0, 'status')
  status.reply('signed_out')
  fireEvent.click(screen.getByText('Sign in with Google'))
  return socket(1, 'start')
}

describe('Google sign-in for personal devboxes', () => {
  beforeEach(() => {
    sockets.length = 0
    open.mockClear()
    vi.stubGlobal('WebSocket', Socket)
  })
  afterEach(() => vi.unstubAllGlobals())

  it('submits the masked code once on the same socket, then enables chat', async () => {
    const auth = await start()
    auth.reply('authorize', consent)
    const input = await screen.findByLabelText('One-time code')
    expect(input.getAttribute('type')).toBe('password')
    expect(screen.getByRole('link').getAttribute('href')).toBe(consent)
    const send = screen.getByText('Send') as HTMLButtonElement
    expect(send.disabled).toBe(true)
    fireEvent.change(input, { target: { value: 'wrong code' } })
    fireEvent.click(screen.getByText('Verify code'))
    expect(auth.send).toHaveBeenCalledOnce()
    fireEvent.change(input, { target: { value: ' test-code ' } })
    fireEvent.click(screen.getByText('Verify code'))
    expect(auth.send.mock.calls).toEqual([
      [JSON.stringify({ action: 'start' })],
      [JSON.stringify({ code: 'test-code' })],
    ])
    expect(open.mock.calls).toEqual([
      [{ kind: 'agy_login' }],
      [{ kind: 'agy_login' }],
    ])
    expect(auth.url).not.toContain('test-code')
    expect(screen.queryByLabelText('One-time code')).toBeNull()
    expect(send.disabled).toBe(true)
    auth.reply('signed_in')
    expect(send.disabled).toBe(false)
    expect(auth.close).toHaveBeenCalledOnce()
  })

  it('keeps one sign-in action and the same dialog as cloning finishes', async () => {
    vi.stubGlobal('matchMedia', () => ({ matches: true }))
    const view = (cloning: boolean) => (
      <ThemeProvider theme={styledThemeDark}>
        <div id={styledThemeDark.portals.default.id} />
        <DevboxNewSession
          onStarted={vi.fn()}
          instance={
            {
              id: 'personal',
              name: 'test-box',
              status: DevboxInstanceStatus.Running,
              agent: DevboxAgentType.Agy,
              agentBilling: [
                {
                  agent: DevboxAgentType.Agy,
                  billing: DevboxBillingMode.Subscription,
                },
              ],
              devbox: {
                autonomy: {
                  default: DevboxAutonomy.Full,
                  max: DevboxAutonomy.Full,
                },
                agents: [
                  {
                    type: DevboxAgentType.Agy,
                    probeStatus: DevboxProbeStatus.Ok,
                    subscriptionModels: [{ id: 'gemini-4-neon' }],
                  },
                ],
              },
              idleState: cloning
                ? {
                    busyReasons: [
                      {
                        terminal_id: 'workspace-hydration',
                        detail: 'cloning 4/10',
                      },
                    ],
                  }
                : null,
            } as DevboxInstanceFragment
          }
        />
      </ThemeProvider>
    )
    const page = render(view(true))
    const status = await socket(0, 'status')
    status.reply('signed_out')
    expect(screen.getByText(/Cloning repositories/)).toBeTruthy()
    expect(screen.queryByLabelText('Prompt')).toBeNull()
    fireEvent.click(screen.getByText(/Sign in with Google/i))
    const auth = await socket(1, 'start')
    auth.reply('authorize', consent)
    const input = await screen.findByLabelText('One-time code')
    fireEvent.change(input, { target: { value: 'fixture' } })
    page.rerender(view(false))
    expect(screen.getByText('test-box is ready')).toBeTruthy()
    expect(screen.getByLabelText('One-time code')).toBe(input)
    expect(screen.queryByLabelText('Prompt')).toBeNull()
    fireEvent.click(screen.getByText('Verify code'))
    auth.reply('signed_in')
    expect(screen.getByLabelText('Prompt')).toBeTruthy()
    expect(screen.queryByText(/Sign in with Google/i)).toBeNull()
  })

  it('waits for the owner to choose a plan on the original connection', async () => {
    const auth = await start()
    auth.reply('authorize', consent)
    fireEvent.change(await screen.findByLabelText('One-time code'), {
      target: { value: 'test-code' },
    })
    fireEvent.click(screen.getByText('Verify code'))
    auth.reply('select_plan', undefined, ['Free', 'Google AI Pro'])
    expect(screen.queryByLabelText('One-time code')).toBeNull()
    expect(auth.send).toHaveBeenCalledTimes(2)
    fireEvent.click(screen.getByText('Google AI Pro'))
    expect(auth.send).toHaveBeenLastCalledWith(JSON.stringify({ plan: 2 }))
    expect((screen.getByText('Send') as HTMLButtonElement).disabled).toBe(true)
    auth.reply('signed_in')
    expect((screen.getByText('Send') as HTMLButtonElement).disabled).toBe(false)
    expect(sockets).toHaveLength(2)
  })

  it('lets the owner restart a failed verification without refreshing', async () => {
    const auth = await start()
    auth.reply('authorize', consent)
    fireEvent.change(await screen.findByLabelText('One-time code'), {
      target: { value: 'test-code' },
    })
    fireEvent.click(screen.getByText('Verify code'))
    auth.reply('error')
    fireEvent.click(screen.getByText('Try again'))
    await socket(2, 'start')
  })

  it('cancels the process and discards late replies and entered text on retry', async () => {
    const auth = await start()
    auth.reply('authorize', consent)
    fireEvent.change(await screen.findByLabelText('One-time code'), {
      target: { value: 'unused' },
    })
    fireEvent.click(screen.getByText('Cancel'))
    expect(auth.close).toHaveBeenCalledOnce()
    auth.reply('signed_in')
    const check = await socket(2, 'status')
    check.reply('signed_out')
    fireEvent.click(screen.getByText('Sign in with Google'))
    const retry = await socket(3, 'start')
    retry.reply('authorize', consent)
    expect(
      ((await screen.findByLabelText('One-time code')) as HTMLInputElement)
        .value
    ).toBe('')
    retry.reply('error')
    expect(await screen.findByText('Check again')).toBeTruthy()
  })

  it('does not open a foreign consent page', async () => {
    const auth = await start()
    auth.reply(
      'authorize',
      consent.replace('accounts.google.com', 'example.org')
    )
    expect(screen.queryByRole('link')).toBeNull()
    expect(auth.close).toHaveBeenCalledOnce()
  })

  it('refuses a remote login socket without TLS', async () => {
    open.mockResolvedValueOnce({
      ...ticket,
      url: 'ws://devbox.example.org/stream',
    })
    render(<Box id="personal" />)
    expect(await screen.findByText('Check again')).toBeTruthy()
    expect(sockets).toHaveLength(0)
  })

  it('keeps a re-login open across transcript updates and clears the old warning', async () => {
    const view = render(
      <Box
        id="personal"
        authError
      />
    )
    const status = await socket(0, 'status')
    status.reply('signed_in')
    fireEvent.click(screen.getByText('Sign in again'))
    const auth = await socket(1, 'start')
    auth.reply('authorize', consent)
    const input = await screen.findByLabelText('One-time code')
    fireEvent.change(input, { target: { value: 'fixture' } })
    view.rerender(<Box id="personal" />)
    view.rerender(
      <Box
        id="personal"
        authError
      />
    )
    expect(auth.close).not.toHaveBeenCalled()
    fireEvent.keyDown(input, { key: 'Enter' })
    auth.reply('signed_in')
    expect(screen.queryByText('Sign in again')).toBeNull()
    expect((screen.getByText('Send') as HTMLButtonElement).disabled).toBe(false)
    expect(sockets).toHaveLength(2)
  })

  it('keeps chat available if an older daemon lacks the status endpoint', async () => {
    open.mockRejectedValueOnce(new Error('unsupported'))
    render(<Box id="personal" />)
    fireEvent.click(await screen.findByText('Check again'))
    const check = await socket(0, 'status')
    check.reply('error')
    expect((screen.getByText('Send') as HTMLButtonElement).disabled).toBe(false)
  })

  it('closes an expired attempt and drops the code', async () => {
    const auth = await start()
    vi.useFakeTimers()
    try {
      auth.reply('authorize', consent)
      fireEvent.change(screen.getByLabelText('One-time code'), {
        target: { value: 'unused' },
      })
      act(() => vi.advanceTimersByTime(300_000))
      expect(auth.close).toHaveBeenCalledOnce()
      expect(auth.send).toHaveBeenCalledOnce()
      expect(screen.queryByLabelText('One-time code')).toBeNull()
    } finally {
      vi.useRealTimers()
    }
  })

  it('does not probe other billing modes and discards a pending check on switch', async () => {
    const view = render(<Box />)
    expect(open).not.toHaveBeenCalled()
    view.rerender(<Box id="old" />)
    const pending = await socket(0, 'status')
    view.rerender(<Box id="new" />)
    pending.reply('signed_in')
    expect((screen.getByText('Send') as HTMLButtonElement).disabled).toBe(true)
    const current = await socket(1, 'status')
    current.reply('signed_in')
    expect((screen.getByText('Send') as HTMLButtonElement).disabled).toBe(false)
  })
})
