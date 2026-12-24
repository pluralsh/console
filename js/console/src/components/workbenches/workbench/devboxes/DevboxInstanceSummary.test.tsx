import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { DevboxInstanceFragment, DevboxInstanceStatus } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { DevboxInstanceSummary, summaryOutdated } from './DevboxInstanceSummary'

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
  it('shows the summary and closes, with no way to rewrite it by hand', () => {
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
    expect(screen.queryByText('Refresh')).toBeNull()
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

  it('says when there is no summary yet', () => {
    renderShelf(instance({}))
    expect(screen.getByText(/No summary yet/)).toBeTruthy()
    expect(screen.queryByText('Summarize')).toBeNull()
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
