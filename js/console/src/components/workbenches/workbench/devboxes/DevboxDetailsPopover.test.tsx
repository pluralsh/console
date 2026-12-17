import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { DevboxFragment } from 'generated/graphql'
import { MemoryRouter } from 'react-router-dom'
import { getAiSettingsDevboxAbsPath } from 'routes/settingsRoutesConst'
import { ThemeProvider } from 'styled-components'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const login = vi.hoisted(() => ({ admin: false }))
vi.mock('components/contexts', () => ({
  useLogin: () => ({ me: { id: 'u1', roles: { admin: login.admin } } }),
}))

const { DevboxDetailsPopover } = await import('./DevboxDetailsPopover')

const box = {
  id: 'box-1',
  name: 'devbox-vm',
  image: 'ghcr.io/example/devbox:1',
  cluster: { id: 'c1', name: 'prod-us' },
  conditions: [{ type: 'ImageOutdated', status: 'True', reason: 'Outdated' }],
} as unknown as DevboxFragment

const open = () => {
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MemoryRouter>
        <DevboxDetailsPopover box={box} />
      </MemoryRouter>
    </ThemeProvider>
  )
  fireEvent.click(screen.getByRole('button', { name: 'devbox-vm' }))
}

describe('DevboxDetailsPopover', () => {
  beforeEach(() => {
    login.admin = false
  })

  it("shows the box's details in place", () => {
    open()
    expect(
      screen.getByRole('dialog', { name: 'devbox-vm details' })
    ).toBeTruthy()
    expect(screen.getByText('prod-us')).toBeTruthy()
    expect(screen.getByText('Base image is outdated')).toBeTruthy()
  })

  it('links to its settings for admins only', () => {
    open()
    expect(screen.queryByRole('link')).toBeNull()
  })

  it('gives admins the settings link', () => {
    login.admin = true
    open()
    expect(
      screen
        .getByRole('link', { name: 'Open in settings' })
        .getAttribute('href')
    ).toBe(getAiSettingsDevboxAbsPath('box-1'))
  })

  it('closes on Escape', () => {
    open()
    fireEvent.keyDown(document.body, { key: 'Escape' })
    expect(screen.queryByRole('dialog')).toBeNull()
  })
})
