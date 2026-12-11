import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it, vi } from 'vitest'

import type {
  DevboxPullRequestFragment,
  DevboxThreadFragment,
} from 'generated/graphql'
import { PrStatus } from 'generated/graphql'

import { ThreadRow } from './DevboxThreadList'

const pr = (n: number, status: PrStatus) =>
  ({
    id: `pr-${n}`,
    title: `PR ${n}`,
    url: `https://github.com/pluralsh/console/pull/${n}`,
    status,
  }) as DevboxPullRequestFragment

function renderRow(prs: DevboxPullRequestFragment[]) {
  const onSelect = vi.fn()
  render(
    // the PR list's title column links within the app
    <MemoryRouter>
      <ThemeProvider theme={styledThemeDark}>
        <ThreadRow
          thread={{ id: 't-1', title: 'Docker daemon' } as DevboxThreadFragment}
          state={'idle' as never}
          selected={false}
          unread={false}
          prs={prs}
          onSelect={onSelect}
        />
      </ThemeProvider>
    </MemoryRouter>
  )
  return onSelect
}

describe('ThreadRow', () => {
  afterEach(() => {
    vi.restoreAllMocks()
  })

  it('shows a single pull request as just its icon, opening it without selecting the thread', () => {
    const open = vi.spyOn(window, 'open').mockReturnValue(null)
    const onSelect = renderRow([pr(4762, PrStatus.Merged)])

    expect(screen.queryByText('#4762')).toBeNull()
    fireEvent.click(screen.getByLabelText('Pull request #4762'))
    expect(open).toHaveBeenCalledWith(
      'https://github.com/pluralsh/console/pull/4762',
      '_blank',
      'noopener,noreferrer'
    )
    expect(onSelect).not.toHaveBeenCalled()

    fireEvent.click(screen.getByText('Docker daemon'))
    expect(onSelect).toHaveBeenCalledOnce()
  })

  it('collapses several pull requests into one chip, whatever their state', () => {
    const onSelect = renderRow([
      pr(1, PrStatus.Open),
      pr(2, PrStatus.Merged),
      pr(3, PrStatus.Closed),
    ])
    expect(screen.getByText('3 PRs')).toBeTruthy()

    fireEvent.click(screen.getByText('3 PRs'))
    expect(onSelect).not.toHaveBeenCalled()
  })

  it('shows no chip for a thread without pull requests', () => {
    renderRow([])
    expect(screen.queryByText(/PR/)).toBeNull()
  })
})
