import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { DevboxInstanceFragment, DevboxInstanceStatus } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

const summarize = vi.fn()
vi.mock('generated/graphql', async (original) => ({
  ...(await original<typeof import('generated/graphql')>()),
  useSummarizeDevboxInstanceMutation: () => [summarize, { loading: false }],
}))
vi.mock('components/utils/SimpleToastContext', () => ({
  useSimpleToast: () => ({ popToast: vi.fn() }),
}))

const { DevboxInstanceSummary, summaryOutdated } = await import(
  './DevboxInstanceSummary'
)

const instance = (attrs: Partial<DevboxInstanceFragment>) =>
  ({ id: 'inst-1', ...attrs }) as DevboxInstanceFragment

const NOW = new Date('2026-12-04T12:00:00Z')

const renderShelf = (inst: DevboxInstanceFragment, onClose = vi.fn()) =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxInstanceSummary
        instance={inst}
        now={NOW}
        onClose={onClose}
      />
    </ThemeProvider>
  )

describe('DevboxInstanceSummary', () => {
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

  it('lists where it runs, how long it has been up and who started it', () => {
    renderShelf(
      instance({
        status: DevboxInstanceStatus.Running,
        awakeSince: '2026-12-04T10:00:00Z',
        user: { id: 'u', name: 'Sam Lee', email: 'sam@example.com' },
        devbox: {
          id: 'box',
          name: 'devbox-vm',
          cluster: { id: 'c', name: 'devbox-dev' },
        } as DevboxInstanceFragment['devbox'],
      })
    )
    const facts = screen.getByLabelText('Instance details')
    expect(facts.textContent).toContain('Clusterdevbox-dev')
    expect(facts.textContent).toContain('Up2h')
    expect(facts.textContent).toContain('Started bySam Lee')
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
