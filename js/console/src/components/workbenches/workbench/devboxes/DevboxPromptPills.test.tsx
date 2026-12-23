import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { AutonomyPillSelect } from './DevboxPromptPills'

const levels = [
  { value: 'manual', label: 'Manual', description: 'Ask first' },
  { value: 'auto', label: 'Auto', description: 'Reviewer approves' },
  { value: 'full', label: 'Full', description: 'Approve everything' },
]

const renderPill = (value: Nullable<string>) =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <AutonomyPillSelect
        levels={levels}
        value={value}
        onSelect={vi.fn()}
      />
    </ThemeProvider>
  )

describe('AutonomyPillSelect', () => {
  it('reads as the current level', () => {
    renderPill('full')
    // the hover title still says what it is
    expect(screen.getByTitle('Autonomy: Full').textContent).toBe('Full')
  })

  it('says Autonomy until a level is set', () => {
    renderPill(null)
    expect(screen.getByTitle('Autonomy').textContent).toBe('Autonomy')
  })
})
