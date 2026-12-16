import {
  DevboxForegroundState,
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import { groupInstances, sessionActivity } from './devboxInstances'

const { Completed, Provisioning, Running, Suspended } = DevboxInstanceStatus

const instance = (
  id: string,
  overrides: Partial<DevboxInstanceTinyFragment> = {}
) =>
  ({
    id,
    status: Running,
    insertedAt: '2026-12-01T00:00:00Z',
    ...overrides,
  }) as DevboxInstanceTinyFragment

describe('groupInstances', () => {
  it('groups by what instances are doing, what needs someone first', () => {
    const groups = groupInstances([
      instance('ended', { status: Completed }),
      instance('asleep', { status: Suspended }),
      instance('starting', { status: Provisioning }),
      instance('up'),
      instance('waiting', {
        foregroundState: DevboxForegroundState.RequiresAction,
      }),
    ])
    expect(groups.map((g) => [g.key, g.instances.map((i) => i.id)])).toEqual([
      ['needsYou', ['waiting']],
      ['running', ['up']],
      ['starting', ['starting']],
      ['suspended', ['asleep']],
      ['completed', ['ended']],
    ])
  })

  it('leaves out empty groups and puts the latest activity first', () => {
    const [group, ...rest] = groupInstances([
      instance('created', { insertedAt: '2026-12-02T00:00:00Z' }),
      instance('active', { lastActivityAt: '2026-12-03T00:00:00Z' }),
      instance('old', { lastActivityAt: '2026-12-01T00:00:00Z' }),
    ])
    expect(rest).toEqual([])
    expect(group.instances.map((i) => i.id)).toEqual([
      'active',
      'created',
      'old',
    ])
  })
})

it('counts sessions only while the instance is up', () => {
  const threads = { runningThreads: 1, waitingThreads: 2 }
  expect(sessionActivity(instance('a', threads))).toEqual([
    '1 running',
    '2 waiting',
  ])
  expect(sessionActivity(instance('a', { waitingThreads: 1 }))).toEqual([
    '1 waiting',
  ])
  expect(
    sessionActivity(instance('a', { ...threads, status: Suspended }))
  ).toEqual([])
})
