import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { DevboxAgentType, DevboxFragment } from 'generated/graphql'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { DevboxRunnerModal } from './DevboxRunnerModal'

describe('DevboxRunnerModal', () => {
  it("shows the runner's basics, with its settings a link away", () => {
    render(
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <DevboxRunnerModal
            open
            onClose={vi.fn()}
            devbox={
              {
                id: 'box-1',
                name: 'devbox-vm',
                status: 'READY',
                browser: true,
                image: 'ghcr.io/pluralsh/devbox:1.2.3',
                cluster: { id: 'c', name: 'devbox-dev' },
                agents: [{ type: DevboxAgentType.Claude, default: true }],
                allowedRepositories: [],
              } as unknown as DevboxFragment
            }
          />
        </ThemeProvider>
      </MemoryRouter>
    )

    expect(screen.getByText('devbox-dev')).toBeTruthy()
    expect(screen.getByText('Claude Code (default)')).toBeTruthy()
    expect(screen.getByText('ghcr.io/pluralsh/devbox:1.2.3')).toBeTruthy()
    expect(
      screen.getByText('Runner settings').closest('a')?.getAttribute('href')
    ).toContain('box-1')
  })
})
