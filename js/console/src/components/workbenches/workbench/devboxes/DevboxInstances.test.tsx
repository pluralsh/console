import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { DevboxInstanceStatus } from 'generated/graphql'
import { MemoryRouter, Outlet, Route, Routes } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const query = vi.hoisted(() => ({
  ids: undefined as string[] | undefined,
  error: undefined as Error | undefined,
}))

vi.mock('components/utils/table/useFetchPaginatedData', () => ({
  useFetchPaginatedData: () => ({
    data: query.ids && {
      workbench: {
        devboxInstances: {
          edges: query.ids.map((id) => ({
            node: {
              id,
              name: id,
              status: DevboxInstanceStatus.Running,
              insertedAt: '2026-12-01T00:00:00Z',
            },
          })),
        },
      },
    },
    loading: !query.ids && !query.error,
    error: query.error,
    refetch: () => {},
  }),
}))
vi.mock('./useDevboxWorkbenchDeltas', () => ({
  useDevboxWorkbenchDeltas: () => {},
}))
vi.mock('./DevboxNewInstance', () => ({
  DevboxNewInstance: () => <div>new instance form</div>,
}))
// rows are virtualized, and jsdom has no layout to show any in
vi.mock('./DevboxInstancesOverview', () => ({
  DevboxInstancesOverview: ({ instances }: { instances?: { id: string }[] }) =>
    instances ? (
      <ul>
        {instances.map(({ id }) => (
          <li key={id}>{id}</li>
        ))}
      </ul>
    ) : (
      <div>loading</div>
    ),
}))

const { DevboxWorkspace } = await import('./DevboxWorkspace')

const open = (search = '') =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MemoryRouter initialEntries={[`/devboxes${search}`]}>
        <Routes>
          <Route element={<Outlet context={{ workbenchId: 'wb-1' }} />}>
            <Route
              path="/devboxes"
              element={<DevboxWorkspace />}
            />
          </Route>
        </Routes>
      </MemoryRouter>
    </ThemeProvider>
  )

describe('the devboxes tab', () => {
  beforeEach(() => {
    query.ids = undefined
    query.error = undefined
  })

  it('lists the instances rather than opening one', () => {
    query.ids = ['quiet-harbor', 'merry-wolf']
    open()
    expect(screen.getAllByRole('listitem')).toHaveLength(2)
    expect(screen.queryByText('new instance form')).toBeNull()
  })

  it('shows the form when there are no instances, or when asked to', () => {
    query.ids = []
    const { unmount } = open()
    expect(screen.getByText('new instance form')).toBeTruthy()
    unmount()

    query.ids = ['quiet-harbor']
    open('?new=1')
    expect(screen.getByText('new instance form')).toBeTruthy()
    expect(screen.queryByRole('listitem')).toBeNull()
  })

  it('shows a failed load, rather than the form', () => {
    query.error = new Error('internal server error')
    open()
    expect(screen.getByText(/internal server error/)).toBeTruthy()
    expect(screen.queryByText('new instance form')).toBeNull()
  })
})
