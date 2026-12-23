import { render, screen } from '@testing-library/react'
import { DevboxInstanceStatus } from 'generated/graphql'
import { beforeEach, describe, expect, it, vi } from 'vitest'

import {
  AwaitingReviewProvider,
  devboxWaitsOnYou,
  useAwaitingReview,
} from './AwaitingReviewContext'

const gql = vi.hoisted(() => ({
  refetch: vi.fn(),
  onData: undefined as undefined | ((opts: unknown) => void),
  pollIntervals: {} as Record<string, number | undefined>,
}))

vi.mock('generated/graphql', async (importOriginal) => {
  const actual = await importOriginal<typeof import('generated/graphql')>()
  const empty = (key: string) => (opts: { pollInterval?: number }) => {
    gql.pollIntervals[key] = opts.pollInterval
    return { data: undefined, loading: false }
  }
  return {
    ...actual,
    usePendingApprovalStacksQuery: empty('stacks'),
    usePendingApprovalAgentRunsQuery: empty('agentRuns'),
    usePendingApprovalWorkbenchActivitiesQuery: empty('activities'),
    usePendingReviewDevboxInstancesQuery: (opts: { pollInterval?: number }) => {
      gql.pollIntervals.devboxes = opts.pollInterval
      return {
        data: {
          devboxReviews: {
            edges: [{ node: { id: 'listed', needsReview: true } }],
          },
        },
        loading: false,
        refetch: gql.refetch,
      }
    },
    useDevboxReviewDeltaSubscription: (opts: {
      onData: (opts: unknown) => void
    }) => {
      gql.onData = opts.onData
      return {}
    },
  }
})

function Count() {
  return <output aria-label="count">{useAwaitingReview().count}</output>
}

const push = (payload: {
  id: string
  status: DevboxInstanceStatus
  needsReview: boolean
}) =>
  gql.onData?.({
    data: { data: { devboxReviewDelta: { delta: 'UPDATE', payload } } },
  })

describe('AwaitingReviewProvider devboxes', () => {
  beforeEach(() => {
    gql.refetch.mockReset()
    render(
      <AwaitingReviewProvider>
        <Count />
      </AwaitingReviewProvider>
    )
  })

  it('counts them, and polls them far less than the rest', () => {
    expect(screen.getByLabelText('count').textContent).toBe('1')
    expect(gql.pollIntervals.devboxes).toBe(5 * 60 * 1000)
    expect(gql.pollIntervals.stacks).toBe(60 * 1000)
  })

  it('refetches only when a pushed instance starts or stops waiting on you', () => {
    const running = DevboxInstanceStatus.Running
    // already listed and still waiting, or not listed and not waiting
    push({ id: 'listed', status: running, needsReview: true })
    push({ id: 'other', status: running, needsReview: false })
    expect(gql.refetch).not.toHaveBeenCalled()

    push({ id: 'other', status: running, needsReview: true })
    expect(gql.refetch).toHaveBeenCalledTimes(1)
    push({ id: 'listed', status: running, needsReview: false })
    expect(gql.refetch).toHaveBeenCalledTimes(2)
  })

  it('drops an instance that ended while it was waiting', () => {
    push({
      id: 'listed',
      status: DevboxInstanceStatus.Completed,
      needsReview: true,
    })
    expect(gql.refetch).toHaveBeenCalledTimes(1)
  })
})

describe('devboxWaitsOnYou', () => {
  it('only counts live instances needing review', () => {
    expect(
      devboxWaitsOnYou({
        status: DevboxInstanceStatus.Suspended,
        needsReview: true,
      })
    ).toBe(true)
    expect(
      devboxWaitsOnYou({
        status: DevboxInstanceStatus.Failed,
        needsReview: true,
      })
    ).toBe(false)
    expect(
      devboxWaitsOnYou({
        status: DevboxInstanceStatus.Running,
        needsReview: false,
      })
    ).toBe(false)
  })
})
