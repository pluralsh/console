import { DevboxForegroundState, DevboxInstanceStatus } from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import { groupDevboxInstances } from './devboxInstanceGroups'

const instance = (
  id: string,
  status: DevboxInstanceStatus,
  extra: {
    foregroundState?: DevboxForegroundState
    needsReview?: boolean
    statusReason?: string
    lastActivityAt?: string
  } = {}
) => ({ id, status, statusReason: null, foregroundState: null, ...extra })

describe('groupDevboxInstances', () => {
  it('groups instances by their main state, what needs review first', () => {
    const groups = groupDevboxInstances([
      instance('running', DevboxInstanceStatus.Running),
      instance('suspended', DevboxInstanceStatus.Suspended),
      instance('asked', DevboxInstanceStatus.Running, {
        foregroundState: DevboxForegroundState.RequiresAction,
      }),
      instance('approval', DevboxInstanceStatus.Running, { needsReview: true }),
      instance('starting', DevboxInstanceStatus.Pending),
      instance('resuming', DevboxInstanceStatus.Provisioning, {
        statusReason: 'resuming',
      }),
      instance('snapshotting', DevboxInstanceStatus.Snapshotting),
      instance('ended', DevboxInstanceStatus.Completed),
    ])

    expect(
      groups.map(({ key, instances }) => [key, instances.map(({ id }) => id)])
    ).toEqual([
      ['needsReview', ['asked', 'approval']],
      ['running', ['running']],
      ['starting', ['starting', 'resuming']],
      ['suspended', ['suspended', 'snapshotting']],
      ['ended', ['ended']],
    ])
  })

  it('lists the most recently active first, and skips empty states', () => {
    const groups = groupDevboxInstances([
      instance('older', DevboxInstanceStatus.Running, {
        lastActivityAt: '2026-12-20T10:00:00Z',
      }),
      instance('newer', DevboxInstanceStatus.Running, {
        lastActivityAt: '2026-12-21T10:00:00Z',
      }),
    ])

    expect(groups).toHaveLength(1)
    expect(groups[0].instances.map(({ id }) => id)).toEqual(['newer', 'older'])
  })
})
