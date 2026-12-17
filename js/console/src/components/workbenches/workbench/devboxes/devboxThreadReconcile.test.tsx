import { ApolloClient, ApolloProvider, InMemoryCache } from '@apollo/client'
import { renderHook } from '@testing-library/react'
import { DevboxThreadStage } from 'generated/graphql'
import { DevboxInstanceThreadsDocument } from 'generated/graphql-documents'
import { ReactNode } from 'react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import { writeDevboxRows } from './devboxRowOrder'
import {
  THREAD_RECONCILE_INTERVAL_MS,
  awaitsThreadUpdate,
  useThreadReconcile,
} from './devboxThreadReconcile'

vi.mock('./devboxRowOrder', () => ({
  writeDevboxRows: vi.fn(() => ({ current: [], stale: [] })),
}))

const threads = [{ id: 't1', stage: DevboxThreadStage.Completed }]

function setup() {
  const client = new ApolloClient({ cache: new InMemoryCache() })
  const query = vi.spyOn(client, 'query').mockResolvedValue({
    data: { devboxInstance: { id: 'i1', threads } },
  } as never)
  const wrapper = ({ children }: { children: ReactNode }) => (
    <ApolloProvider client={client}>{children}</ApolloProvider>
  )
  return { client, query, wrapper }
}

describe('awaitsThreadUpdate', () => {
  it('is true while any thread is running or needs review', () => {
    expect(
      awaitsThreadUpdate([
        { stage: DevboxThreadStage.Completed },
        { stage: DevboxThreadStage.Running },
      ])
    ).toBe(true)
    expect(awaitsThreadUpdate([{ stage: DevboxThreadStage.NeedsReview }])).toBe(
      true
    )
    expect(awaitsThreadUpdate([{ stage: DevboxThreadStage.Completed }])).toBe(
      false
    )
    expect(awaitsThreadUpdate(null)).toBe(false)
  })
})

describe('useThreadReconcile', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => {
    vi.useRealTimers()
    vi.mocked(writeDevboxRows).mockClear()
  })

  it("re-reads the instance's threads and writes them in updatedAt order", async () => {
    const { client, query, wrapper } = setup()
    renderHook(() => useThreadReconcile('i1', true), { wrapper })

    await vi.advanceTimersByTimeAsync(THREAD_RECONCILE_INTERVAL_MS)
    expect(query).toHaveBeenCalledWith({
      query: DevboxInstanceThreadsDocument,
      variables: { id: 'i1' },
      fetchPolicy: 'no-cache',
    })
    expect(writeDevboxRows).toHaveBeenCalledWith(
      client.cache,
      DevboxInstanceThreadsDocument,
      ['devboxInstance', 'threads'],
      'DevboxThread',
      threads
    )
  })

  it("doesn't poll once every thread is completed", async () => {
    const { query, wrapper } = setup()
    renderHook(() => useThreadReconcile('i1', false), { wrapper })

    await vi.advanceTimersByTimeAsync(THREAD_RECONCILE_INTERVAL_MS * 3)
    expect(query).not.toHaveBeenCalled()
  })
})
