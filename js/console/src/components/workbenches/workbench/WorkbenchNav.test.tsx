import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it } from 'vitest'

import { WorkbenchNav } from './WorkbenchNav'

function nav(tab: string) {
  return (
    <MockedProvider mocks={[]}>
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <WorkbenchNav
            workbenchId="wb-1"
            basePath="/workbenches/wb-1"
            tab={tab}
            filesEnabled
            hasInProgressJobs={false}
          />
        </ThemeProvider>
      </MemoryRouter>
    </MockedProvider>
  )
}

const renderNav = (tab = '') => render(nav(tab))

// expanded, items show their labels; collapsed, only icons named by aria-label
const isCollapsed = () => screen.queryByText('Recent jobs') === null

describe('WorkbenchNav', () => {
  afterEach(() => localStorage.clear())

  it.each(['jobs', 'monitoring', 'files'])(
    'collapses on arriving at %s, however it was reached',
    (tab) => {
      const { rerender } = renderNav()
      expect(isCollapsed()).toBe(false)

      rerender(nav(tab))

      expect(isCollapsed()).toBe(true)
    }
  )

  it('collapses when it opens on one of those pages', () => {
    renderNav('monitoring')

    expect(isCollapsed()).toBe(true)
  })

  it('stays expanded once expanded there, until the page changes', () => {
    const { rerender } = renderNav('monitoring')
    fireEvent.click(screen.getByLabelText('Expand'))
    expect(isCollapsed()).toBe(false)

    // re-rendering the same page leaves it expanded
    rerender(nav('monitoring'))
    expect(isCollapsed()).toBe(false)

    rerender(nav('files'))
    expect(isCollapsed()).toBe(true)
  })

  it('expands again on leaving them, if it collapsed itself', () => {
    const { rerender } = renderNav()
    rerender(nav('monitoring'))
    // moving between those pages keeps it collapsed
    rerender(nav('files'))
    expect(isCollapsed()).toBe(true)

    rerender(nav(''))

    expect(isCollapsed()).toBe(false)
  })

  it('stays collapsed on leaving them, if the user collapsed it', () => {
    const { rerender } = renderNav()
    fireEvent.click(screen.getByText('Collapse'))
    rerender(nav('monitoring'))

    rerender(nav(''))

    expect(isCollapsed()).toBe(true)
  })

  it("doesn't re-expand after a manual expand and collapse there", () => {
    const { rerender } = renderNav()
    rerender(nav('monitoring'))
    fireEvent.click(screen.getByLabelText('Expand'))
    fireEvent.click(screen.getByText('Collapse'))

    rerender(nav(''))

    expect(isCollapsed()).toBe(true)
  })

  it('stays expanded on other pages', () => {
    const { rerender } = renderNav()

    rerender(nav('evals'))

    expect(isCollapsed()).toBe(false)
  })

  it('collapses and expands from its toggle', () => {
    renderNav()

    fireEvent.click(screen.getByText('Collapse'))
    expect(isCollapsed()).toBe(true)

    fireEvent.click(screen.getByLabelText('Expand'))
    expect(isCollapsed()).toBe(false)
  })
})
