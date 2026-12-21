import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { CompactRowTail } from './WorkbenchCompactJobs'

describe('CompactRowTail', () => {
  it('shows who started the row and a short age', () => {
    vi.useFakeTimers({ now: new Date('2026-12-21T12:00:00Z') })
    render(
      <ThemeProvider theme={styledThemeDark}>
        <CompactRowTail
          user={{ name: 'Sam Lee' }}
          date="2026-12-21T11:56:00Z"
        />
      </ThemeProvider>
    )
    vi.useRealTimers()

    expect(screen.getByText('4m').getAttribute('title')).toBe('4 minutes ago')
    expect(screen.getByText('SL')).toBeTruthy()
  })
})
