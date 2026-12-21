import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { SidebarContext, SidebarProvider } from 'components/layout/Sidebar'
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
  const { isExpanded, isExpansionLocked } = use(SidebarContext)
  return <span>{`${isExpanded}:${isExpansionLocked}`}</span>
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

  it("is always expanded on a workbench, leaving the user's choice alone", () => {
    localStorage.setItem('plural-sidebar-expanded', 'false')

    renderProvider('/workbenches/wb-1/monitoring')

    expect(screen.getByText('true:true')).toBeTruthy()
    expect(localStorage.getItem('plural-sidebar-expanded')).toBe('false')
  })

  it('can collapse on a devbox, remembering that apart from elsewhere', () => {
    localStorage.setItem('plural-sidebar-expanded', 'false')

    const { unmount } = renderProvider('/workbenches/wb-1/devboxes/instances/i')
    // expanded until first collapsed there
    expect(screen.getByText('true:false')).toBeTruthy()
    unmount()

    localStorage.setItem('plural-sidebar-expanded-devboxes', 'false')
    renderProvider('/workbenches/wb-1/devboxes')
    expect(screen.getByText('false:false')).toBeTruthy()
  })

  it("follows the user's choice everywhere else", () => {
    localStorage.setItem('plural-sidebar-expanded', 'false')

    renderProvider('/workbenches/alerts')

    expect(screen.getByText('false:false')).toBeTruthy()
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
