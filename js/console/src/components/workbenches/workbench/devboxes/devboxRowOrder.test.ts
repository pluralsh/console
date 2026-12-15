import { gql, InMemoryCache } from '@apollo/client'
import { describe, expect, it } from 'vitest'
import {
  freshDevboxRows,
  isAtLeastAsNew,
  isStaleDevboxRow,
  writeDevboxDelta,
} from './devboxRowOrder'

const THREAD_DELTA = gql`
  subscription ThreadDelta($instanceId: ID!) {
    devboxThreadDelta(instanceId: $instanceId) {
      payload {
        id
        stage
        updatedAt
      }
    }
  }
`

const thread = (stage: string, updatedAt: string) => ({
  devboxThreadDelta: {
    __typename: 'DevboxThreadDelta',
    payload: { __typename: 'DevboxThread', id: 't1', stage, updatedAt },
  },
})

const readStage = (cache: InMemoryCache) =>
  cache.readFragment<{ stage: string }>({
    id: 'DevboxThread:t1',
    fragment: gql`
      fragment S on DevboxThread {
        stage
      }
    `,
  })?.stage

// what DevboxInstanceView does with each thread delta
function apply(cache: InMemoryCache, data: ReturnType<typeof thread>) {
  if (!isStaleDevboxRow(cache, 'DevboxThread', data.devboxThreadDelta.payload))
    writeDevboxDelta(cache, THREAD_DELTA, { instanceId: 'i1' }, data)
}

describe('isAtLeastAsNew', () => {
  it('orders by the microseconds Date.parse would drop', () => {
    expect(
      isAtLeastAsNew(
        '2026-12-15T17:30:07.293124Z',
        '2026-12-15T17:30:07.293123Z'
      )
    ).toBe(true)
    expect(
      isAtLeastAsNew(
        '2026-12-15T17:30:07.293122Z',
        '2026-12-15T17:30:07.293123Z'
      )
    ).toBe(false)
  })

  it('takes rows it cannot order', () => {
    expect(isAtLeastAsNew(null, '2026-12-15T17:30:07.293123Z')).toBe(true)
    expect(isAtLeastAsNew('2026-12-15T17:30:07.293123Z', null)).toBe(true)
  })
})

describe('devbox row deltas', () => {
  it("an older delta arriving last doesn't overwrite the newer row", () => {
    const cache = new InMemoryCache()

    // the turn ended, then the next one started: their deltas arrive swapped
    apply(cache, thread('RUNNING', '2026-12-15T17:30:07.000002Z'))
    apply(cache, thread('COMPLETED', '2026-12-15T17:30:07.000001Z'))
    expect(readStage(cache)).toBe('RUNNING')

    apply(cache, thread('COMPLETED', '2026-12-15T17:30:08.000000Z'))
    expect(readStage(cache)).toBe('COMPLETED')
  })

  it('keeps only the rows the cache has nothing newer of', () => {
    const cache = new InMemoryCache()
    apply(cache, thread('RUNNING', '2026-12-15T17:30:07.000002Z'))

    const rows = freshDevboxRows(cache, 'DevboxThread', [
      { id: 't1', updatedAt: '2026-12-15T17:30:07.000001Z' },
      { id: 't2', updatedAt: '2026-12-15T17:30:07.000001Z' },
      null,
    ])
    expect(rows.map((r) => r.id)).toEqual(['t2'])
  })
})
