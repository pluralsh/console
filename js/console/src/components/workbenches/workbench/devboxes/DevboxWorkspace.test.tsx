import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import {
  DevboxAgentFragment,
  DevboxAgentType,
  DevboxProbeStatus,
  DevboxStatus,
} from 'generated/graphql'
import {
  MemoryRouter,
  Outlet,
  Route,
  Routes,
  useLocation,
} from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { beforeEach, describe, expect, it, vi } from 'vitest'

import { DevboxWorkspace } from './DevboxWorkspace'

const gql = vi.hoisted(() => ({
  boxes: [] as unknown[],
  create: vi.fn(),
}))

vi.mock('generated/graphql', async (importOriginal) => {
  const actual = await importOriginal<typeof import('generated/graphql')>()
  return {
    ...actual,
    useWorkbenchDevboxesQuery: () => ({
      data: { workbench: { devboxes: gql.boxes, configuration: null } },
      loading: false,
    }),
    useWorkbenchDevboxSnapshotsQuery: () => ({
      data: { workbench: { devboxSnapshots: { edges: [] } } },
    }),
    useCreateDevboxInstanceMutation: () => [gql.create, { loading: false }],
    useRestoreDevboxSnapshotMutation: () => [vi.fn(), { loading: false }],
    useDeleteDevboxSnapshotMutation: () => [vi.fn(), { loading: false }],
  }
})

vi.mock('./devboxCredentials', async (importOriginal) => ({
  ...(await importOriginal<typeof import('./devboxCredentials')>()),
  useAgentCredentials: () => ({ credentials: [] }),
  useWorkbenchAllowsSubscriptions: () => false,
}))

// the list has its own queries and tests; this only needs to see it's there
vi.mock('./DevboxInstanceList', () => ({
  DevboxInstanceList: () => <div>instance list</div>,
}))

const box = {
  id: 'box-1',
  name: 'devbox-vm',
  status: DevboxStatus.Ready,
  allowedRepositories: [],
  agents: [
    {
      type: DevboxAgentType.Claude,
      default: true,
      probeStatus: DevboxProbeStatus.Ok,
      defaultModel: 'sonnet',
      models: [{ id: 'sonnet', name: 'Sonnet' }],
    } as DevboxAgentFragment,
  ],
}

function Search() {
  return <output aria-label="search">{useLocation().search}</output>
}

function renderAt(path: string) {
  return render(
    <ThemeProvider theme={styledThemeDark}>
      <MemoryRouter initialEntries={[path]}>
        <Routes>
          <Route element={<Outlet context={{ workbenchId: 'wb-1' }} />}>
            <Route
              path="/devboxes"
              element={
                <>
                  <DevboxWorkspace />
                  <Search />
                </>
              }
            />
          </Route>
        </Routes>
      </MemoryRouter>
    </ThemeProvider>
  )
}

describe('DevboxWorkspace', () => {
  beforeEach(() => {
    gql.boxes = [box]
    gql.create.mockReset()
  })

  it('shows just the instance list without ?new', () => {
    renderAt('/devboxes')
    expect(screen.getByText('instance list')).toBeTruthy()
    expect(screen.queryByText('Start a devbox')).toBeNull()
  })

  it('opens the start form in a modal over the list', async () => {
    renderAt('/devboxes?new=1')
    expect(screen.getByText('instance list')).toBeTruthy()
    expect(
      await screen.findByRole('dialog', { name: 'Start a devbox' })
    ).toBeTruthy()

    fireEvent.click(screen.getByRole('button', { name: 'Launch instance' }))
    expect(gql.create).toHaveBeenCalledWith(
      expect.objectContaining({
        variables: expect.objectContaining({ workbenchId: 'wb-1' }),
      })
    )
  })

  it('closing the modal drops the start params and keeps the rest', async () => {
    renderAt('/devboxes?new=1&devbox=box-1&snapshot=snap-1&q=web')
    fireEvent.click(await screen.findByRole('button', { name: 'Cancel' }))

    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
    expect(screen.getByLabelText('search').textContent).toBe('?q=web')
    expect(screen.getByText('instance list')).toBeTruthy()
  })

  it('offers to attach a devbox when the workbench has none', async () => {
    gql.boxes = []
    renderAt('/devboxes?new=1')
    expect(await screen.findByText(/No devboxes attached/)).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Launch instance' })).toBeNull()
    expect(screen.getByText('Attach devbox')).toBeTruthy()
  })
})
