import { gql, InMemoryCache } from '@apollo/client'
import { describe, expect, it } from 'vitest'
import { isAtLeastAsNew, writeDevboxRows } from './devboxRowOrder'

// subscriptions selecting just what the tests write, so every row is complete
const INDEX_DELTA = gql`
  subscription IndexDelta($instanceId: ID!) {
    devboxInstanceIndexDelta(instanceId: $instanceId) {
      payload {
        threads {
          id
          stage
          foregroundState
          updatedAt
        }
      }
    }
  }
`

const STATUS_DELTA = gql`
  subscription StatusDelta($id: ID) {
    devboxInstanceStatusDelta(id: $id) {
      payload {
        id
        summary
        updatedAt
        idleState {
          busyReasons
        }
      }
    }
  }
`

const T1 = '2026-12-15T17:30:07.000001Z'
const T2 = '2026-12-15T17:30:07.000002Z'
const T3 = '2026-12-15T17:30:08.000000Z'

const newCache = () => new InMemoryCache()

const THREAD = gql`
  fragment T on DevboxThread {
    id
    stage
    foregroundState
    updatedAt
  }
`

const INSTANCE = gql`
  fragment I on DevboxInstance {
    id
    summary
    updatedAt
    idleState {
      busyReasons
    }
  }
`

const thread = (stage: string, updatedAt: string) => ({
  __typename: 'DevboxThread',
  id: 't1',
  stage,
  foregroundState: stage === 'RUNNING' ? 'RUNNING' : 'IDLE',
  updatedAt,
})

const writeThreads = (
  cache: InMemoryCache,
  rows: ReturnType<typeof thread>[]
) =>
  writeDevboxRows(
    cache,
    INDEX_DELTA,
    ['devboxInstanceIndexDelta', 'payload', 'threads'],
    'DevboxThread',
    // the payload's other fields don't matter to the write
    rows as any
  )

const readThread = (cache: InMemoryCache) =>
  cache.readFragment<ReturnType<typeof thread>>({
    id: 'DevboxThread:t1',
    fragment: THREAD,
  })

describe('isAtLeastAsNew', () => {
  it('orders by the microseconds Date.parse would drop', () => {
    expect(isAtLeastAsNew(T2, T1)).toBe(true)
    expect(isAtLeastAsNew(T1, T2)).toBe(false)
    expect(isAtLeastAsNew(T2, T2)).toBe(true)
  })

  it('takes rows it cannot order', () => {
    expect(isAtLeastAsNew(null, T1)).toBe(true)
    expect(isAtLeastAsNew(T1, null)).toBe(true)
  })
})

describe('writeDevboxRows', () => {
  it("an older delta arriving last doesn't overwrite the newer row", () => {
    const cache = newCache()

    // the turn ended, then the next one started: their deltas arrive swapped
    writeThreads(cache, [thread('RUNNING', T2)])
    const { current, stale } = writeThreads(cache, [thread('COMPLETED', T1)])
    expect(readThread(cache)).toMatchObject({ stage: 'RUNNING', updatedAt: T2 })
    expect(current).toHaveLength(0)
    expect(stale).toHaveLength(1)

    writeThreads(cache, [thread('COMPLETED', T3)])
    expect(readThread(cache)).toMatchObject({
      stage: 'COMPLETED',
      foregroundState: 'IDLE',
      updatedAt: T3,
    })
  })

  // a response selecting less of the row (DevboxInstanceTiny, from summarizing
  // the instance) moved updatedAt on: an older delta's fields it didn't carry
  // still land, the ones it did keep their newer values
  it('fills in fields a newer write never carried from an older delta', () => {
    const cache = newCache()
    cache.writeFragment({
      id: 'DevboxInstance:i1',
      fragment: gql`
        fragment Tiny on DevboxInstance {
          id
          summary
          updatedAt
        }
      `,
      data: {
        __typename: 'DevboxInstance',
        id: 'i1',
        summary: 'newer summary',
        updatedAt: T2,
      },
    })

    writeDevboxRows(
      cache,
      STATUS_DELTA,
      ['devboxInstanceStatusDelta', 'payload'],
      'DevboxInstance',
      [
        {
          __typename: 'DevboxInstance',
          id: 'i1',
          summary: 'older summary',
          updatedAt: T1,
          idleState: { __typename: 'DevboxIdleState', busyReasons: [] },
        } as any,
      ]
    )

    expect(
      cache.readFragment({ id: 'DevboxInstance:i1', fragment: INSTANCE })
    ).toMatchObject({
      summary: 'newer summary',
      updatedAt: T2,
      idleState: { busyReasons: [] },
    })
  })

  it('writes rows the cache has never seen', () => {
    const cache = newCache()
    const { current } = writeThreads(cache, [thread('RUNNING', T1)])
    expect(current.map((t) => t.id)).toEqual(['t1'])
    expect(readThread(cache)).toMatchObject({ stage: 'RUNNING' })
  })
})
