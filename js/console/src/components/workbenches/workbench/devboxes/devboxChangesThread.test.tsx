import { renderHook } from '@testing-library/react'
import { DevboxThreadKind } from 'generated/graphql'
import { ReactNode } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { describe, expect, it, vi } from 'vitest'

const changesQuery = vi.fn((_options: unknown) => ({
  data: undefined,
  previousData: undefined,
  error: undefined,
  loading: false,
  refetch: vi.fn(),
}))
let instance: unknown = undefined
vi.mock('generated/graphql', async (original) => ({
  ...(await original<typeof import('generated/graphql')>()),
  useDevboxChangesQuery: (options: unknown) => changesQuery(options),
  useDevboxInstanceQuery: () => ({ data: instance }),
}))

const { useDevboxChanges } = await import('./devboxChanges')

const at = (path: string) =>
  function Wrapper({ children }: { children: ReactNode }) {
    return <MemoryRouter initialEntries={[path]}>{children}</MemoryRouter>
  }

const lastOptions = () =>
  changesQuery.mock.calls.at(-1)?.[0] as {
    variables: { threadId?: string }
    skip: boolean
  }

describe('useDevboxChanges', () => {
  it("asks for the thread in view's changes, a subagent's being its parent's", () => {
    instance = {
      devboxInstance: {
        id: 'box',
        threads: [
          { id: 'parent', kind: DevboxThreadKind.Thread },
          {
            id: 'sub',
            kind: DevboxThreadKind.Subagent,
            parent: { id: 'parent' },
          },
        ],
      },
    }
    renderHook(() => useDevboxChanges('box', true), {
      wrapper: at('/?thread=sub'),
    })

    expect(lastOptions().variables.threadId).toBe('parent')
    expect(lastOptions().skip).toBe(false)
  })

  it('waits for the threads rather than asking for every thread at once', () => {
    instance = undefined
    renderHook(() => useDevboxChanges('box', true), { wrapper: at('/') })

    expect(lastOptions().skip).toBe(true)
  })
})
