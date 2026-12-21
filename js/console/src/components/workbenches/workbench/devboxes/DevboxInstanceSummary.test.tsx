import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { DevboxInstanceFragment, DevboxInstanceStatus } from 'generated/graphql'
import { MemoryRouter } from 'react-router-dom'
import { getAiSettingsDevboxAbsPath } from 'routes/settingsRoutesConst'
import { ThemeProvider } from 'styled-components'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const summarize = vi.fn()
vi.mock('generated/graphql', async (original) => ({
  ...(await original<typeof import('generated/graphql')>()),
  useSummarizeDevboxInstanceMutation: () => [summarize, { loading: false }],
}))
vi.mock('components/utils/SimpleToastContext', () => ({
  useSimpleToast: () => ({ popToast: vi.fn() }),
}))

const login = vi.hoisted(() => ({ admin: false }))
vi.mock('components/contexts', () => ({
  useLogin: () => ({ me: { id: 'u1', roles: { admin: login.admin } } }),
}))

const { DevboxInstanceSummary, summaryOutdated } = await import(
  './DevboxInstanceSummary'
)

const instance = (attrs: Partial<DevboxInstanceFragment>) =>
  ({ id: 'inst-1', ...attrs }) as DevboxInstanceFragment

const renderShelf = (inst: DevboxInstanceFragment, onClose = vi.fn()) =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MemoryRouter>
        <DevboxInstanceSummary
          instance={inst}
          now={new Date('2026-12-04T12:00:00Z')}
          onClose={onClose}
        />
      </MemoryRouter>
    </ThemeProvider>
  )

const withBox = instance({
  status: DevboxInstanceStatus.Running,
  awakeSince: '2026-12-04T09:45:00Z',
  devbox: {
    id: 'box-1',
    name: 'devbox-vm',
    image: 'ghcr.io/example/devbox:1',
    cluster: { id: 'c1', name: 'prod-us' },
    conditions: [{ type: 'ImageOutdated', status: 'True', reason: 'Outdated' }],
  } as DevboxInstanceFragment['devbox'],
})

describe('DevboxInstanceSummary', () => {
  beforeEach(() => {
    login.admin = false
  })

  it('shows where the instance runs and the details of its box', () => {
    renderShelf(withBox)
    for (const text of [
      'Up 2h 15m',
      'prod-us',
      'devbox-vm',
      'ghcr.io/example/devbox:1',
      'Base image is outdated',
    ])
      expect(screen.getByText(text)).toBeTruthy()
  })

  it("links to its box's settings for admins only", () => {
    const { unmount } = renderShelf(withBox)
    expect(screen.queryByRole('link')).toBeNull()
    unmount()
    login.admin = true
    renderShelf(withBox)
    expect(
      screen
        .getByRole('link', { name: 'Open in settings' })
        .getAttribute('href')
    ).toBe(getAiSettingsDevboxAbsPath('box-1'))
  })

  it('shows the summary, refreshes it and closes', () => {
    const onClose = vi.fn()
    renderShelf(
      instance({
        summary: 'Fixing the flaky ingest test.',
        summarizedAt: '2026-12-04T10:00:00Z',
        lastActivityAt: '2026-12-04T11:00:00Z',
      }),
      onClose
    )
    expect(screen.getByText('Fixing the flaky ingest test.')).toBeTruthy()
    expect(screen.getByText(/there has been activity since/)).toBeTruthy()
    fireEvent.click(screen.getByText('Refresh'))
    expect(summarize).toHaveBeenCalled()
    fireEvent.click(screen.getByLabelText('Close summary'))
    expect(onClose).toHaveBeenCalled()
  })

  it('offers to write a summary when there is none', () => {
    renderShelf(instance({}))
    expect(screen.getByText(/No summary yet/)).toBeTruthy()
    expect(screen.getByText('Summarize')).toBeTruthy()
  })

  it('counts a summary as outdated only once there was activity after it', () => {
    const at = '2026-12-04T10:00:00Z'
    expect(summaryOutdated({ summarizedAt: at, lastActivityAt: at })).toBe(
      false
    )
    expect(
      summaryOutdated({
        summarizedAt: at,
        lastActivityAt: '2026-12-04T10:00:01Z',
      })
    ).toBe(true)
    expect(summaryOutdated({ summarizedAt: null, lastActivityAt: at })).toBe(
      false
    )
  })
})
