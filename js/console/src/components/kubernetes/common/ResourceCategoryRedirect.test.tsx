import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { PageHeaderContext } from 'components/cd/ContinuousDeployment'
import { PageSidebarNav } from 'components/layout/PageSidebarNav'
import { ReactNode, useMemo, useState } from 'react'
import {
  createMemoryRouter,
  Outlet,
  RouterProvider,
  useLocation,
} from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { useSectionLinkSearch } from '../Navigation'
import { DataSelectInputs, DataSelectProvider } from './DataSelect'
import { NavigateKeepingSearch } from './NavigateKeepingSearch'
import { ResourceCategory } from './ResourceCategory'

vi.mock('../Cluster', () => ({ useNamespaces: () => ['plural', 'default'] }))

// the namespace combo box measures itself, which jsdom can't
vi.stubGlobal(
  'ResizeObserver',
  class {
    observe() {}
    unobserve() {}
    disconnect() {}
  }
)

function Where() {
  const { pathname, search } = useLocation()
  return <output aria-label="location">{pathname + search}</output>
}

function Sidebar() {
  return (
    <PageSidebarNav
      pathPrefix="/k/c1"
      directory={[
        { path: 'workloads', label: 'Workloads' },
        { path: 'network', label: 'Network' },
        { path: 'logs', label: 'Logs' },
      ]}
      linkSearch={useSectionLinkSearch()}
    />
  )
}

// the kubernetes dashboard's Navigation: the namespace select persisting
// across sections, the sidebar, and the section's tabs pushed into the
// layout's toolbar state
function Layout() {
  const [headerContent, setHeaderContent] = useState<ReactNode>()
  const ctx = useMemo(
    () => ({ setHeaderContent, setHeaderAction: () => {} }),
    []
  )
  return (
    <DataSelectProvider>
      <DataSelectInputs />
      <Sidebar />
      <Where />
      <div>{headerContent}</div>
      <PageHeaderContext value={ctx}>
        <Outlet />
      </PageHeaderContext>
    </DataSelectProvider>
  )
}

function renderDashboard(start: string) {
  const router = createMemoryRouter(
    [
      {
        path: '/k/c1',
        element: <Layout />,
        children: [
          {
            path: 'workloads/deployments',
            element: <div>deployments table</div>,
          },
          {
            path: 'network',
            element: (
              <ResourceCategory
                basePath="/k/c1/network"
                directory={[
                  { path: 'services', label: 'Services' },
                  { path: 'ingresses', label: 'Ingresses' },
                ]}
              />
            ),
            children: [
              {
                index: true,
                element: <NavigateKeepingSearch to="services" />,
              },
              { path: 'services', element: <div>services table</div> },
            ],
          },
        ],
      },
    ],
    { initialEntries: [start] }
  )
  render(
    <ThemeProvider theme={styledThemeDark}>
      <RouterProvider router={router} />
    </ThemeProvider>
  )
}

const location = () => screen.getByLabelText('location').textContent

describe('switching kubernetes sections with a namespace selected', () => {
  it("lands on the section's first tab, keeping the namespace", async () => {
    renderDashboard('/k/c1/workloads/deployments?namespace=plural')
    fireEvent.click(screen.getByRole('link', { name: 'Network' }))

    expect(await screen.findByText('services table')).toBeTruthy()
    expect(location()).toBe('/k/c1/network/services?namespace=plural')
  })

  it('only carries the namespace, into sections that filter by it', () => {
    renderDashboard('/k/c1/workloads/deployments?namespace=plural&filter=api')
    const href = (name: string) =>
      screen.getByRole('link', { name }).getAttribute('href')

    expect(href('Network')).toBe('/k/c1/network?namespace=plural')
    expect(href('Logs')).toBe('/k/c1/logs')
  })

  it("the section's redirect keeps the query it's opened with", async () => {
    renderDashboard('/k/c1/network?namespace=plural')

    expect(await screen.findByText('services table')).toBeTruthy()
    expect(location()).toBe('/k/c1/network/services?namespace=plural')
  })
})
