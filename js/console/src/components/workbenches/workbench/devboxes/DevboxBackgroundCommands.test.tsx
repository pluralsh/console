import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { DevboxBackgroundCommands } from './DevboxBackgroundCommands'

const renderShelf = (commands: { id: string; label: string }[]) =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxBackgroundCommands commands={commands} />
    </ThemeProvider>
  )

describe('DevboxBackgroundCommands', () => {
  it('renders nothing without commands', () => {
    const { container } = renderShelf([])
    expect(container.innerHTML).toBe('')
  })

  it('starts collapsed and lists the commands when opened', () => {
    renderShelf([
      { id: 'bg-1', label: 'npm run build' },
      { id: 'bg-2', label: 'go test ./...' },
    ])
    const trigger = screen.getByRole('button', {
      name: /2 background commands/,
    })
    expect(trigger.getAttribute('aria-expanded')).toBe('false')
    fireEvent.click(trigger)
    expect(trigger.getAttribute('aria-expanded')).toBe('true')
    screen.getByText('npm run build')
    screen.getByText('go test ./...')
  })
})
