import { render, screen } from '@testing-library/react'
import { DevboxInstanceStatus } from 'generated/graphql'
import { MemoryRouter, Route, Routes, useLocation } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import {
  lastDevboxInstance,
  rememberDevboxInstance,
} from './devboxLastInstance'

type Instance = { id: string; status: DevboxInstanceStatus; insertedAt: string }

const queries = vi.hoisted(() => ({
  list: [] as Instance[],
  byId: {} as Record<string, Instance | null>,
}))

vi.mock('generated/graphql', async (importOriginal) => ({
  ...(await importOriginal<typeof import('generated/graphql')>()),
  useWorkbenchDevboxInstancesQuery: () => ({
    data: {
      workbench: {
        devboxInstances: { edges: queries.list.map((node) => ({ node })) },
      },
    },
  }),
  useDevboxInstanceQuery: ({
    variables,
    skip,
  }: {
    variables: { id: string }
    skip?: boolean
  }) =>
    skip
      ? { called: false, loading: false }
      : {
          called: true,
          loading: false,
          data: { devboxInstance: queries.byId[variables.id] ?? null },
        },
}))
vi.mock('./DevboxNewInstance', () => ({
  DevboxNewInstance: () => <div>new instance</div>,
}))

const { DevboxLanding } = await import('./DevboxWorkspace')

const WB = 'wb-1'
const instance = (
  id: string,
  status = DevboxInstanceStatus.Running,
  insertedAt = '2026-12-01T00:00:00Z'
): Instance => ({ id, status, insertedAt })

function Where() {
  const { pathname, search } = useLocation()
  return <div>at {`${pathname}${search}`}</div>
}

const land = () =>
  render(
    <MemoryRouter initialEntries={[`/workbenches/${WB}/devboxes`]}>
      <Routes>
        <Route
          path="/workbenches/:id/devboxes"
          element={<DevboxLanding workbenchId={WB} />}
        />
        <Route
          path="*"
          element={<Where />}
        />
      </Routes>
    </MemoryRouter>
  )

describe('DevboxLanding', () => {
  beforeEach(() => {
    queries.list = [
      instance('newest', DevboxInstanceStatus.Running, '2026-12-05T00:00:00Z'),
      instance('older', DevboxInstanceStatus.Running, '2026-12-02T00:00:00Z'),
    ]
    queries.byId = {}
  })
  afterEach(() => localStorage.clear())

  it('opens the latest live instance with nothing remembered', () => {
    land()
    expect(screen.getByText(/^at /).textContent).toMatch(/instances\/newest$/)
  })

  it('returns to the instance and thread last open in the workbench', () => {
    rememberDevboxInstance(WB, { instanceId: 'older', threadId: 't-9' })
    land()
    expect(screen.getByText(/^at /).textContent).toMatch(
      /instances\/older\?thread=t-9$/
    )
  })

  it('finds a remembered instance past the first page of the switcher', () => {
    queries.byId.archived = instance('archived')
    rememberDevboxInstance(WB, { instanceId: 'archived' })
    land()
    expect(screen.getByText(/^at /).textContent).toMatch(/instances\/archived$/)
  })

  it('forgets a remembered instance that ended, or is gone', () => {
    queries.list.push(instance('ended', DevboxInstanceStatus.Completed))
    rememberDevboxInstance(WB, { instanceId: 'ended' })
    land()
    expect(screen.getByText(/^at /).textContent).toMatch(/instances\/newest$/)
    expect(lastDevboxInstance(WB)).toBeNull()

    rememberDevboxInstance(WB, { instanceId: 'deleted' })
    land()
    expect(lastDevboxInstance(WB)).toBeNull()
  })

  it('remembers per workbench', () => {
    rememberDevboxInstance('wb-2', { instanceId: 'older' })
    land()
    expect(screen.getByText(/^at /).textContent).toMatch(/instances\/newest$/)
  })
})
