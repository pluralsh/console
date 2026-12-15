import { MockedProvider, MockedResponse } from '@apollo/client/testing'
import { cleanup, renderHook, waitFor } from '@testing-library/react'
import { DevboxPlanDocumentsDocument } from 'generated/graphql-documents'
import { ReactNode } from 'react'
import { afterEach, describe, expect, it } from 'vitest'
import { publishDevboxPlans } from './devboxPlansStore'
import { useDevboxThreadPlans } from './useDevboxThreadPlans'

const thread = { id: 't1', sessionId: 's1', kind: 'THREAD' } as never
const sub = {
  id: 'sub1',
  sessionId: 's2',
  kind: 'SUBAGENT',
  parent: { id: 't1' },
} as never
const other = { id: 't2', sessionId: 's3', kind: 'THREAD' } as never

const listed = (instanceId: string): MockedResponse => ({
  request: {
    query: DevboxPlanDocumentsDocument,
    variables: { instanceId, threadId: 't1' },
  },
  result: {
    data: {
      devboxPlanDocuments: [
        {
          __typename: 'DevboxPlanDocument',
          path: '/home/dev/.threads/t1/.plans/from-daemon.md',
          title: 'From daemon',
          threadId: 't1',
          agent: null,
          size: 10,
          modifiedAt: '2026-12-02T00:00:00Z',
        },
      ],
    },
  },
})

const wrap =
  (mocks: MockedResponse[]) =>
  ({ children }: { children: ReactNode }) => (
    <MockedProvider mocks={mocks}>{children}</MockedProvider>
  )

// unmounted first: clearing the store re-renders a hook still mounted, outside act
afterEach(() => {
  cleanup()
  publishDevboxPlans(null, {})
})

describe('useDevboxThreadPlans', () => {
  it('lists the plans the daemon knows, beside the ones the timeline saw', async () => {
    publishDevboxPlans('i1', {
      s1: [
        {
          path: '/home/dev/.claude/plans/seen.md',
          title: 'Seen',
          updatedAt: '2026-12-03T00:00:00Z',
        },
      ],
    })
    const { result } = renderHook(
      () => useDevboxThreadPlans('i1', thread, [thread], true),
      { wrapper: wrap([listed('i1'), listed('i1')]) }
    )

    // the timeline's plan shows at once, the daemon's once it answers
    expect(result.current.map((p) => p.title)).toEqual(['Seen'])
    await waitFor(() =>
      expect(result.current.map((p) => p.title)).toEqual([
        'Seen',
        'From daemon',
      ])
    )
  })

  it("includes a subagent's plans, and no other thread's", () => {
    const at = (path: string, updatedAt: string) => ({
      path,
      title: path,
      updatedAt,
    })
    publishDevboxPlans('i3', {
      s1: [at('/p/parent.md', '2026-12-01T00:00:00Z')],
      s2: [at('/p/sub.md', '2026-12-02T00:00:00Z')],
      s3: [at('/p/other.md', '2026-12-03T00:00:00Z')],
    })
    const { result } = renderHook(
      () => useDevboxThreadPlans('i3', thread, [thread, sub, other], false),
      { wrapper: wrap([]) }
    )
    expect(result.current.map((p) => p.path)).toEqual([
      '/p/sub.md',
      '/p/parent.md',
    ])
  })

  it('asks nothing of a box that is not running', async () => {
    const { result } = renderHook(
      () => useDevboxThreadPlans('i2', thread, [thread], false),
      { wrapper: wrap([]) }
    )
    await new Promise((r) => setTimeout(r, 20))
    expect(result.current).toEqual([])
  })
})
