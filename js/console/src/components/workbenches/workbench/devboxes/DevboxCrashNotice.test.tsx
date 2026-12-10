import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it } from 'vitest'

import { crashNoticeVisible, DevboxCrashNotice } from './DevboxCrashNotice'

const hoursAgo = (hours: number) =>
  new Date(Date.now() - hours * 3600_000).toISOString()

const renderNotice = (
  crashedAt: Nullable<string>,
  crashReason = 'killed for exceeding its memory limit'
) =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxCrashNotice instance={{ id: 'box', crashedAt, crashReason }} />
    </ThemeProvider>
  )

describe('crashNoticeVisible', () => {
  it('shows a recent crash, until it is dismissed or grows old', () => {
    const recent = hoursAgo(1)
    expect(crashNoticeVisible(recent, null)).toBe(true)
    expect(crashNoticeVisible(recent, recent)).toBe(false)
    expect(crashNoticeVisible(recent, hoursAgo(30))).toBe(true)
    expect(crashNoticeVisible(hoursAgo(7), null)).toBe(false)
    expect(crashNoticeVisible(null, null)).toBe(false)
  })
})

describe('DevboxCrashNotice', () => {
  afterEach(() => localStorage.clear())

  it('says the box ran out of memory, and stays dismissed', () => {
    const crashedAt = hoursAgo(1)
    const { unmount } = renderNotice(crashedAt)
    expect(screen.getByText(/ran out of memory/)).toBeTruthy()

    fireEvent.click(screen.getByRole('button'))
    expect(screen.queryByText(/ran out of memory/)).toBeNull()
    unmount()

    renderNotice(crashedAt)
    expect(screen.queryByText(/ran out of memory/)).toBeNull()
  })

  it('shows a crash that is not memory with its reason', () => {
    renderNotice(hoursAgo(1), 'the box crashed')
    expect(screen.getByText(/crashed and was restored/)).toBeTruthy()
  })
})
