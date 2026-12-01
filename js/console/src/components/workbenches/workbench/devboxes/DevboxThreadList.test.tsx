import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import type {
  DevboxPullRequestFragment,
  DevboxThreadFragment,
} from 'generated/graphql'

import { ThreadRow } from './DevboxThreadList'

describe('ThreadRow', () => {
  it('links each open pull request without selecting the thread', () => {
    const onSelect = vi.fn()
    const pr = {
      id: 'pr-1',
      title: 'Keep dockerd reachable',
      url: 'https://github.com/pluralsh/console/pull/4762',
    } as DevboxPullRequestFragment
    render(
      <ThemeProvider theme={styledThemeDark}>
        <ThreadRow
          thread={{ id: 't-1', title: 'Docker daemon' } as DevboxThreadFragment}
          state={'idle' as never}
          selected={false}
          unread={false}
          openPrs={[pr]}
          onSelect={onSelect}
        />
      </ThemeProvider>
    )
    const link = screen.getByRole('link', {
      name: 'Open pull request: Keep dockerd reachable',
    })
    expect(link.getAttribute('href')).toBe(pr.url)
    expect(link.getAttribute('target')).toBe('_blank')
    fireEvent.click(link)
    expect(onSelect).not.toHaveBeenCalled()

    fireEvent.click(screen.getByText('Docker daemon'))
    expect(onSelect).toHaveBeenCalledOnce()
  })
})
