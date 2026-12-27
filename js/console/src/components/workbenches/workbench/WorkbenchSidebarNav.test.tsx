import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import {
  SIDEBAR_COLLAPSED_WIDTH_PX,
  SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX,
  SIDEBAR_MAX_EXPANDED_WIDTH_PX,
  SidebarContext,
  SidebarProvider,
  sidebarModeForPath,
  useSidebarMode,
  useSidebarWidth,
} from 'components/layout/Sidebar'
import { use } from 'react'
import { Link, MemoryRouter, useNavigate } from 'react-router-dom'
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

  it('keeps one expanded state, whatever the mode', () => {
    const { unmount } = renderProvider('/workbenches/wb-1/monitoring')
    expect(screen.getByText('false')).toBeTruthy()

    fireEvent.click(screen.getByText('false'))
    expect(screen.getByText('true')).toBeTruthy()
    unmount()

    renderProvider('/cd/clusters')
    expect(screen.getByText('true')).toBeTruthy()
  })
})

describe('sidebar width', () => {
  afterEach(() => localStorage.clear())

  function WidthProbe() {
    const { setIsExpanded } = use(SidebarContext)
    const { width, setExpandedWidth } = useSidebarWidth()
    return (
      <>
        <span>{`width:${width}`}</span>
        <button
          type="button"
          onClick={() => setIsExpanded((x) => !x)}
        >
          toggle
        </button>
        <button
          type="button"
          onClick={() => setExpandedWidth(10_000)}
        >
          widest
        </button>
      </>
    )
  }

  it("is the collapsed width collapsed, the user's (within limits) expanded", () => {
    render(
      <MemoryRouter>
        <SidebarProvider>
          <WidthProbe />
        </SidebarProvider>
      </MemoryRouter>
    )
    expect(screen.getByText(`width:${SIDEBAR_COLLAPSED_WIDTH_PX}`)).toBeTruthy()

    fireEvent.click(screen.getByText('toggle'))
    expect(
      screen.getByText(`width:${SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX}`)
    ).toBeTruthy()

    fireEvent.click(screen.getByText('widest'))
    expect(
      screen.getByText(`width:${SIDEBAR_MAX_EXPANDED_WIDTH_PX}`)
    ).toBeTruthy()
  })
})

describe('sidebar modes', () => {
  afterEach(() => {
    localStorage.clear()
    sessionStorage.clear()
  })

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
        <HistoryButtons />
      </>
    )
  }

  function HistoryButtons() {
    const navigate = useNavigate()
    return (
      <>
        <button
          type="button"
          onClick={() => navigate(-1)}
        >
          back
        </button>
        <button
          type="button"
          onClick={() => navigate(1)}
        >
          forward
        </button>
      </>
    )
  }

  const renderModes = (path: string) =>
    render(
      <MemoryRouter initialEntries={[path]}>
        <SidebarProvider>
          <ModeProbe />
        </SidebarProvider>
      </MemoryRouter>
    )

  it('follows back and forward on the pages both share', () => {
    renderModes('/')
    expect(screen.getByText('infra:')).toBeTruthy()

    fireEvent.click(screen.getByText('workbenches'))
    expect(screen.getByText('infra:')).toBeTruthy()
    fireEvent.click(screen.getByText('wb-2'))
    expect(screen.getByText('workbench:wb-2')).toBeTruthy()

    // back on the list it was opened from home, so it's in infra mode again
    fireEvent.click(screen.getByText('back'))
    expect(screen.getByText('infra:')).toBeTruthy()
    fireEvent.click(screen.getByText('forward'))
    expect(screen.getByText('workbench:wb-2')).toBeTruthy()
  })

  it('goes back to the workbench mode a shared page was shown in', () => {
    renderModes('/workbenches/wb-1')

    fireEvent.click(screen.getByText('workbenches'))
    expect(screen.getByText('workbench:wb-1')).toBeTruthy()
    fireEvent.click(screen.getByText('cd'))
    expect(screen.getByText('infra:')).toBeTruthy()

    fireEvent.click(screen.getByText('back'))
    expect(screen.getByText('workbench:wb-1')).toBeTruthy()
  })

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
  it('groups the pages under the workbench, named while it loads', () => {
    renderNav('/workbenches/wb-1/jobs')

    const group = screen.getByRole('group', { name: 'Workbench Workbench' })
    const links = [...group.querySelectorAll('a')]
    expect(links[0]?.textContent).toBe('Workbench')
    expect(links[0]?.getAttribute('href')).toBe('/workbenches/wb-1')
    expect(links.map((link) => link.textContent)).toContain('Jobs')
  })

  it("marks the workbench current on its pages that aren't one of these", () => {
    renderNav('/workbenches/wb-1/edit')

    const current = document.querySelector('[aria-current="page"]')
    expect(current?.textContent).toBe('Workbench')
  })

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
