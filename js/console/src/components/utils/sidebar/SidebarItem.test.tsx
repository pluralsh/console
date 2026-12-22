import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { SidebarContext } from 'components/layout/Sidebar'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { SidebarItem } from './SidebarItem'

const renderItem = (isExpanded: boolean) =>
  render(
    <MemoryRouter>
      <ThemeProvider theme={styledThemeDark}>
        <SidebarContext value={{ isExpanded, setIsExpanded: () => {} }}>
          <SidebarItem
            asLink
            to="/"
            expandedLabel="Home"
            expandedContent={<span>wordmark</span>}
          >
            <span>logomark</span>
          </SidebarItem>
        </SidebarContext>
      </ThemeProvider>
    </MemoryRouter>
  )

describe('SidebarItem expanded content', () => {
  it('replaces the label when expanded, still named for screen readers', () => {
    renderItem(true)
    expect(screen.getByText('wordmark')).toBeTruthy()
    expect(screen.queryByText('Home')).toBeNull()
    expect(screen.getByLabelText('Home')).toBeTruthy()
  })

  it('is just the icon when collapsed', () => {
    renderItem(false)
    expect(screen.queryByText('wordmark')).toBeNull()
    expect(screen.getByText('logomark')).toBeTruthy()
  })
})
