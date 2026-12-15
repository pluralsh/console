import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { ThemeProvider } from 'styled-components'

import { SimpleToastProvider } from 'components/utils/SimpleToastContext'
import { act } from 'react'
import { DevboxBrowserView, rfbConstructor } from './DevboxBrowserTab'
import { DevboxWorkspaceApi } from './devboxWorkspaceApi'

const resume = vi.hoisted(() => vi.fn())
vi.mock('generated/graphql', async (importOriginal) => {
  const actual = await importOriginal<typeof import('generated/graphql')>()
  return {
    ...actual,
    useDevboxInstanceQuery: () => ({
      data: {
        devboxInstance: { status: actual.DevboxInstanceStatus.Suspended },
      },
    }),
    useResumeDevboxInstanceMutation: () => [resume, { loading: false }],
  }
})

const rfb = vi.hoisted(() => ({
  connects: true,
  instances: [] as {
    url: string
    viewOnly: boolean
    focused: boolean
    disconnect: () => void
    focus: () => void
  }[],
}))

vi.mock('@novnc/novnc/lib/rfb', () => ({
  default: class {
    scaleViewport = false
    resizeSession = true
    viewOnly = true
    focused = false
    constructor(
      _target: HTMLElement,
      public url: string
    ) {
      rfb.instances.push(this)
    }
    addEventListener(name: string, fn: () => void) {
      if (name === 'connect' && rfb.connects) fn()
    }
    disconnect() {}
    focus() {
      this.focused = true
    }
  },
}))

const voxl = vi.hoisted(() => ({
  urls: [] as { url: string; protocols: string[] }[],
  canPick: true,
  picks: [] as boolean[],
  onPick: null as Nullable<(result: unknown) => void>,
  onBlank: null as Nullable<(blank: boolean) => void>,
  refits: 0,
}))

vi.mock('./voxlClient', () => ({
  VOXL_SUBPROTOCOL: 'voxl',
  connectVoxl: (
    _target: HTMLElement,
    url: string,
    protocols: string[],
    {
      onConnect,
      onPick,
      onBlank,
    }: {
      onConnect: (f: { pick: boolean }) => void
      onPick: (result: unknown) => void
      onBlank: (blank: boolean) => void
    }
  ) => {
    voxl.urls.push({ url, protocols })
    voxl.onPick = onPick
    voxl.onBlank = onBlank
    onConnect({ pick: voxl.canPick })
    return {
      disconnect() {},
      focus() {},
      pick: (on: boolean) => voxl.picks.push(on),
      refit: () => voxl.refits++,
    }
  },
}))

const voxlTicket = {
  url: 'https://console.example.com/ext/devbox/streams/s1',
  token: 'tok',
  subprotocols: ['voxl'],
}

const openStream = vi.fn(
  async (): Promise<{
    url: string
    token: string
    subprotocols?: string[]
  }> => ({
    url: 'https://console.example.com/ext/devbox/streams/s1',
    token: 'tok',
  })
)

const api = { openStream } as unknown as DevboxWorkspaceApi

const onMove = vi.fn()
const onPick = vi.fn()

function renderView({
  view = api,
  live = true,
  placement = 'panel',
}: {
  view?: DevboxWorkspaceApi
  live?: boolean
  placement?: 'panel' | 'main'
} = {}) {
  return render(
    <ThemeProvider theme={styledThemeDark}>
      <SimpleToastProvider>
        <DevboxBrowserView
          instanceId="inst"
          api={view}
          live={live}
          placement={placement}
          onMove={onMove}
          onPick={onPick}
        />
      </SimpleToastProvider>
    </ThemeProvider>
  )
}

describe('DevboxBrowserView', () => {
  const requestFullscreen = vi.fn(() => Promise.resolve())

  beforeEach(() => {
    rfb.instances = []
    rfb.connects = true
    voxl.urls = []
    voxl.canPick = true
    voxl.picks = []
    voxl.refits = 0
    openStream.mockClear()
    onMove.mockClear()
    onPick.mockClear()
    requestFullscreen.mockClear()
    HTMLElement.prototype.requestFullscreen = requestFullscreen
  })

  it('shows the browser in control, with no controls in the way', async () => {
    renderView()
    await waitFor(() =>
      expect(openStream).toHaveBeenCalledWith({ kind: 'vnc' })
    )
    await waitFor(() => expect(rfb.instances).toHaveLength(1))
    expect(rfb.instances[0].url).toContain('token=tok')
    expect(rfb.instances[0].viewOnly).toBe(false)
    await waitFor(() =>
      expect(screen.queryByText(/Starting the box's browser/)).toBeNull()
    )
    expect(screen.queryByRole('textbox')).toBeNull()
    expect(screen.queryByRole('switch')).toBeNull()
  })

  it('streams with voxl when the ticket carries its subprotocol', async () => {
    openStream.mockResolvedValueOnce({
      url: 'https://console.example.com/ext/devbox/streams/s1',
      token: 'tok',
      subprotocols: ['voxl'],
    })
    renderView()
    await waitFor(() => expect(voxl.urls).toHaveLength(1))
    expect(voxl.urls[0].url).toContain('token=tok')
    expect(voxl.urls[0].protocols).toEqual(['voxl'])
    expect(rfb.instances).toHaveLength(0)
    await waitFor(() =>
      expect(screen.queryByText(/Starting the box's browser/)).toBeNull()
    )
  })

  it('shows the desktop once the last window closes, and reopens it from the dock', async () => {
    openStream.mockResolvedValueOnce(voxlTicket)
    renderView()
    await waitFor(() => expect(voxl.onBlank).not.toBeNull())
    expect(screen.getByRole('button', { name: 'Browser' })).toBeTruthy()
    act(() => voxl.onBlank?.(true))
    const dock = screen.getByRole('button', { name: 'Open browser' })
    fireEvent.click(dock)
    // shown right away, in case a black page was taken for a closed window
    expect(screen.getByRole('button', { name: 'Browser' })).toBeTruthy()
    expect(screen.getByText('Opening the browser')).toBeTruthy()
    fireEvent.click(dock)
    fireEvent.click(dock)
    await waitFor(() =>
      expect(openStream).toHaveBeenLastCalledWith({
        kind: 'vnc',
        url: 'about:blank',
      })
    )
    // one tab, however often it's clicked while pending
    expect(openStream).toHaveBeenCalledTimes(2)
    expect(voxl.urls).toHaveLength(1)
    // fitted as soon as the box accepts the tab
    await waitFor(() => expect(voxl.refits).toBeGreaterThan(0))
    act(() => voxl.onBlank?.(false))
    expect(screen.getByRole('button', { name: 'Browser' })).toBeTruthy()
    expect(screen.queryByText('Opening the browser')).toBeNull()
    expect(voxl.refits).toBeGreaterThan(1)
  })

  it('reopens on a web page where the console only allows those', async () => {
    openStream.mockResolvedValueOnce(voxlTicket)
    renderView()
    await waitFor(() => expect(voxl.onBlank).not.toBeNull())
    act(() => voxl.onBlank?.(true))
    openStream.mockRejectedValueOnce(
      new Error('the browser can only open http(s) urls')
    )
    fireEvent.click(screen.getByRole('button', { name: 'Open browser' }))
    await waitFor(() =>
      expect(openStream).toHaveBeenLastCalledWith({
        kind: 'vnc',
        url: 'https://www.google.com/',
      })
    )
    expect(screen.queryByText(/Couldn't open the browser/)).toBeNull()
  })

  it("fits a reopened window even when an older box doesn't answer", async () => {
    openStream.mockResolvedValueOnce(voxlTicket)
    renderView()
    await waitFor(() => expect(voxl.onBlank).not.toBeNull())
    vi.useFakeTimers()
    try {
      act(() => voxl.onBlank?.(true))
      let drop: (e: Error) => void = () => {}
      openStream.mockReturnValueOnce(
        new Promise((_, reject) => {
          drop = reject
        })
      )
      const refits = voxl.refits
      fireEvent.click(screen.getByRole('button', { name: 'Open browser' }))
      await act(() => vi.advanceTimersByTimeAsync(1000))
      expect(voxl.refits).toBeGreaterThan(refits)
      await act(async () =>
        drop(
          new Error(
            "the connection to the devbox's cluster dropped mid-request; try again"
          )
        )
      )
      expect(screen.queryByText(/Couldn't open the browser/)).toBeNull()
      act(() => voxl.onBlank?.(false))
      expect(screen.queryByRole('button', { name: 'Open browser' })).toBeNull()
    } finally {
      vi.useRealTimers()
    }
  })

  it("says when a reopened window doesn't show, and lets it be retried", async () => {
    openStream.mockResolvedValueOnce(voxlTicket)
    renderView()
    await waitFor(() => expect(voxl.onBlank).not.toBeNull())
    vi.useFakeTimers()
    try {
      act(() => voxl.onBlank?.(true))
      fireEvent.click(screen.getByRole('button', { name: 'Open browser' }))
      await act(() => vi.advanceTimersByTimeAsync(15_000))
      expect(screen.getByText(/isn't showing/)).toBeTruthy()
      fireEvent.click(screen.getByRole('button', { name: 'Open browser' }))
      expect(openStream).toHaveBeenCalledTimes(3)
      await act(() => vi.advanceTimersByTimeAsync(15_000))
      // reloading reconnects the stream, which fits the box's windows
      fireEvent.click(screen.getByRole('button', { name: 'Reload browser' }))
      expect(screen.queryByText(/isn't showing/)).toBeNull()
      await act(() => vi.advanceTimersByTimeAsync(0))
      expect(openStream).toHaveBeenLastCalledWith({ kind: 'vnc' })
    } finally {
      vi.useRealTimers()
    }
  })

  it('picks an element in the page for the prompt', async () => {
    openStream.mockResolvedValueOnce(voxlTicket)
    renderView()
    fireEvent.click(
      await screen.findByRole('button', { name: 'Select an element' })
    )
    expect(voxl.picks).toEqual([true])
    expect(screen.getByText(/Click an element to add it/)).toBeTruthy()

    const element = {
      url: 'http://localhost:3000/',
      selector: 'button[data-testid="save"]',
      tag: 'button',
      text: 'Save',
    }
    act(() => voxl.onPick?.({ element }))
    expect(onPick).toHaveBeenCalledWith(element)
    expect(screen.queryByText(/Click an element to add it/)).toBeNull()
    expect(
      screen.getByRole('button', { name: 'Select an element' })
    ).toBeTruthy()
  })

  it('stops picking when asked, and says when a pick fails', async () => {
    openStream.mockResolvedValueOnce(voxlTicket)
    renderView()
    const select = await screen.findByRole('button', {
      name: 'Select an element',
    })
    fireEvent.click(select)
    fireEvent.click(screen.getByRole('button', { name: 'Stop selecting' }))
    expect(voxl.picks).toEqual([true, false])
    act(() => voxl.onPick?.({ cancelled: true }))
    expect(onPick).not.toHaveBeenCalled()

    fireEvent.click(screen.getByRole('button', { name: 'Select an element' }))
    act(() => voxl.onPick?.({ error: 'the browser has no open tab' }))
    expect(await screen.findByText(/the browser has no open tab/)).toBeTruthy()
    expect(onPick).not.toHaveBeenCalled()
  })

  it('offers no picking where the box streams over VNC', async () => {
    renderView()
    await waitFor(() => expect(rfb.instances).toHaveLength(1))
    expect(
      screen.queryByRole('button', { name: 'Select an element' })
    ).toBeNull()
  })

  it('says why the browser could not be reached, and reconnects', async () => {
    openStream.mockRejectedValueOnce(
      new Error('chromium exited (exit status 1): No usable sandbox!')
    )
    renderView()
    expect(await screen.findByText(/No usable sandbox!/)).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Open browser' }))
    await waitFor(() => expect(openStream).toHaveBeenCalledTimes(2))
    await waitFor(() => expect(rfb.instances).toHaveLength(1))
  })

  it('shows the browser starting until it connects', async () => {
    rfb.connects = false
    renderView()
    await waitFor(() => expect(rfb.instances).toHaveLength(1))
    expect(screen.getByText(/Starting the box's browser/)).toBeTruthy()
  })

  it('requests fullscreen and focuses the session', async () => {
    renderView()
    await waitFor(() => expect(rfb.instances).toHaveLength(1))
    fireEvent.click(
      await screen.findByRole('button', { name: 'View fullscreen' })
    )
    await waitFor(() => expect(requestFullscreen).toHaveBeenCalled())
    await waitFor(() => expect(rfb.instances[0].focused).toBe(true))
  })

  it('moves from the sidebar to the main view', async () => {
    renderView()
    fireEvent.click(
      await screen.findByRole('button', { name: 'Open in main view' })
    )
    expect(onMove).toHaveBeenCalledTimes(1)
  })

  it('moves from the main view back to the sidebar', async () => {
    renderView({ placement: 'main' })
    fireEvent.click(
      await screen.findByRole('button', { name: 'Move to sidebar' })
    )
    expect(onMove).toHaveBeenCalledTimes(1)
    expect(
      screen.queryByRole('button', { name: 'Open in main view' })
    ).toBeNull()
  })

  it('offers to resume a suspended box', () => {
    renderView({ live: false })
    expect(screen.getByText('Instance is suspended')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Resume' }))
    expect(resume).toHaveBeenCalled()
    expect(openStream).not.toHaveBeenCalled()
  })

  it('finds the client class however the CommonJS module is wrapped', () => {
    class Client {}
    expect(rfbConstructor({ default: Client })).toBe(Client)
    expect(rfbConstructor({ default: { default: Client } })).toBe(Client)
    expect(() => rfbConstructor({ default: {} })).toThrow(/didn't load/)
  })

  it('explains when streams are unavailable', () => {
    renderView({ view: {} as DevboxWorkspaceApi })
    expect(screen.getByText('Browser unavailable')).toBeTruthy()
    expect(openStream).not.toHaveBeenCalled()
  })
})
