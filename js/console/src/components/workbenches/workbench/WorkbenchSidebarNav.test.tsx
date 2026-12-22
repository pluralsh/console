import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import {
  SidebarContext,
  SidebarProvider,
  useExpandSidebarOnMount,
} from 'components/layout/Sidebar'
import { use } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { workbenchIdFromPath } from 'routes/workbenchesRoutesConsts'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it } from 'vitest'

import { WorkbenchSidebarNav } from './WorkbenchSidebarNav'

describe('workbenchIdFromPath', () => {
  it("finds the workbench on a single workbench's pages", () => {
    expect(workbenchIdFromPath('/workbenches/wb-1')).toBe('wb-1')
    expect(workbenchIdFromPath('/workbenches/wb-1/jobs/job-1')).toBe('wb-1')
  })

  it('ignores the top-level workbenches pages that look like one', () => {
    for (const page of ['alerts', 'issues', 'evals', 'usage', 'create'])
      expect(workbenchIdFromPath(`/workbenches/${page}`)).toBeNull()
    expect(workbenchIdFromPath('/workbenches/integrations/create')).toBeNull()
    expect(workbenchIdFromPath('/workbenches')).toBeNull()
    expect(workbenchIdFromPath('/cd/clusters')).toBeNull()
  })
})

function ExpansionProbe() {
  const { isExpanded, setIsExpanded } = use(SidebarContext)
  return (
    <button
      type="button"
      onClick={() => setIsExpanded((x) => !x)}
    >{`${isExpanded}`}</button>
  )
}

const renderProvider = (path: string) =>
  render(
    <MemoryRouter initialEntries={[path]}>
      <SidebarProvider>
        <ExpansionProbe />
      </SidebarProvider>
    </MemoryRouter>
  )

describe('SidebarProvider', () => {
  afterEach(() => localStorage.clear())

  it('is expanded on a workbench until collapsed there', () => {
    localStorage.setItem('plural-sidebar-expanded', 'false')

    const { unmount } = renderProvider('/workbenches/wb-1/monitoring')
    expect(screen.getByText('true')).toBeTruthy()

    fireEvent.click(screen.getByText('true'))
    expect(screen.getByText('false')).toBeTruthy()
    unmount()

    // remembered across the workbench's pages
    renderProvider('/workbenches/wb-1/devboxes')
    expect(screen.getByText('false')).toBeTruthy()
  })

  it('expands again on a page that asks to, like Launch', () => {
    localStorage.setItem('plural-sidebar-expanded-workbench', 'false')
    function Launch() {
      useExpandSidebarOnMount()
      return <ExpansionProbe />
    }

    render(
      <MemoryRouter initialEntries={['/workbenches/wb-1']}>
        <SidebarProvider>
          <Launch />
        </SidebarProvider>
      </MemoryRouter>
    )
    expect(screen.getByText('true')).toBeTruthy()

    // and can still be collapsed there
    fireEvent.click(screen.getByText('true'))
    expect(screen.getByText('false')).toBeTruthy()
  })

  it("follows the user's choice everywhere else", () => {
    localStorage.setItem('plural-sidebar-expanded', 'false')
    localStorage.setItem('plural-sidebar-expanded-workbench', 'true')

    renderProvider('/workbenches/alerts')

    expect(screen.getByText('false')).toBeTruthy()
  })
})

const renderNav = (path: string) =>
  render(
    <MockedProvider mocks={[]}>
      <MemoryRouter initialEntries={[path]}>
        <ThemeProvider theme={styledThemeDark}>
          <WorkbenchSidebarNav workbenchId="wb-1" />
        </ThemeProvider>
      </MemoryRouter>
    </MockedProvider>
  )

describe('WorkbenchSidebarNav', () => {
  it("lists the workbench's pages, marking the current one", () => {
    renderNav('/workbenches/wb-1/monitoring')

    for (const label of ['Launch', 'Devboxes', 'Jobs', 'Work items', 'Evals'])
      expect(screen.getByText(label)).toBeTruthy()
    expect(
      screen.getByText('Monitoring').closest('a')?.getAttribute('aria-current')
    ).toBe('page')
    expect(
      screen.getByText('Launch').closest('a')?.getAttribute('aria-current')
    ).toBeNull()
  })

  it('opens work items on its issues or alerts', () => {
    const { unmount } = renderNav('/workbenches/wb-1')
    expect(screen.queryByText('Issues')).toBeNull()
    unmount()

    renderNav('/workbenches/wb-1/alerts')

    expect(screen.getByText('Issues')).toBeTruthy()
    expect(
      screen.getByText('Alerts').closest('a')?.getAttribute('aria-current')
    ).toBe('page')
  })
})
