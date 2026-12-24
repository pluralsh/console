import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

vi.mock('./applicationUpdate', () => ({
  useApplicationUpdateAvailable: () => true,
  reloadApplicationUpdate: vi.fn(),
}))

const { SidebarContext } = await import('./Sidebar')
const { ApplicationUpdateNavButton } = await import(
  './ApplicationUpdateNavButton'
)

const renderButton = (isExpanded: boolean) =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <SidebarContext value={{ isExpanded, setIsExpanded: () => {} }}>
        <ApplicationUpdateNavButton />
      </SidebarContext>
    </ThemeProvider>
  )

describe('ApplicationUpdateNavButton', () => {
  it('is a labelled button in the expanded sidebar', () => {
    renderButton(true)
    expect(screen.getByRole('button', { name: /Update/ })).toBeTruthy()
  })

  it('is just its icon in the collapsed one', () => {
    renderButton(false)
    expect(screen.getByRole('button', { name: 'Update console' })).toBeTruthy()
    expect(screen.queryByText('Update')).toBeNull()
  })
})
