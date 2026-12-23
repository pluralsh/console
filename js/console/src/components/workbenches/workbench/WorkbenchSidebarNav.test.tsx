import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import {
  SidebarContext,
  SidebarProvider,
  sidebarModeForPath,
  useExpandSidebarOnMount,
  useSidebarMode,
} from 'components/layout/Sidebar'
import { use } from 'react'
import { Link, MemoryRouter } from 'react-router-dom'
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

describe('sidebar modes', () => {
  afterEach(() => localStorage.clear())

  it('is workbench mode on a workbench, infra mode on infra pages', () => {
    expect(sidebarModeForPath('/workbenches/wb-1/jobs')).toEqual({
      mode: 'workbench',
      workbenchId: 'wb-1',
    })
    expect(sidebarModeForPath('/cd/clusters')).toEqual({ mode: 'infra' })
    expect(sidebarModeForPath('/')).toEqual({ mode: 'infra' })
  })

  it('keeps the mode on pages both share', () => {
    for (const path of [
      '/workbenches',
      '/workbenches/tools',
      '/settings/global',
      '/profile',
    ])
      expect(sidebarModeForPath(path)).toBeNull()
  })

  function ModeProbe() {
    const { mode, workbenchId } = useSidebarMode()
    return (
      <>
        <span>{`${mode}:${workbenchId ?? ''}`}</span>
        <Link to="/workbenches">workbenches</Link>
        <Link to="/cd/clusters">cd</Link>
        <Link to="/workbenches/wb-2">wb-2</Link>
      </>
    )
  }

  it('stays in workbench mode on the workbenches list, until an infra page', () => {
    render(
      <MemoryRouter initialEntries={['/workbenches/wb-1']}>
        <SidebarProvider>
          <ModeProbe />
        </SidebarProvider>
      </MemoryRouter>
    )
    expect(screen.getByText('workbench:wb-1')).toBeTruthy()

    fireEvent.click(screen.getByText('workbenches'))
    expect(screen.getByText('workbench:wb-1')).toBeTruthy()

    fireEvent.click(screen.getByText('cd'))
    expect(screen.getByText('infra:')).toBeTruthy()

    // and the list keeps infra mode, until a workbench
    fireEvent.click(screen.getByText('workbenches'))
    expect(screen.getByText('infra:')).toBeTruthy()
    fireEvent.click(screen.getByText('wb-2'))
    expect(screen.getByText('workbench:wb-2')).toBeTruthy()
  })
})

const renderNav = (path: string) =>
  render(
    <MockedProvider mocks={[]}>
      <MemoryRouter initialEntries={[path]}>
        <ThemeProvider theme={styledThemeDark}>
          <SidebarContext value={{ isExpanded: true, setIsExpanded: () => {} }}>
            <WorkbenchSidebarNav workbenchId="wb-1" />
          </SidebarContext>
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

  it('has work items as one page, current on its issues or alerts', () => {
    renderNav('/workbenches/wb-1/alerts')

    expect(screen.queryByText('Issues')).toBeNull()
    expect(screen.queryByText('Alerts')).toBeNull()
    const workItems = screen.getByText('Work items').closest('a')
    expect(workItems?.getAttribute('aria-current')).toBe('page')
    expect(workItems?.getAttribute('href')).toBe('/workbenches/wb-1/issues')
  })

  it("marks none current on a page that isn't the workbench's", () => {
    renderNav('/workbenches')

    expect(document.querySelector('[aria-current="page"]')).toBeNull()
  })
})
