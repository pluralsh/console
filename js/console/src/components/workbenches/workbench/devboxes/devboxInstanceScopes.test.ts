import { describe, expect, it } from 'vitest'

import { DevboxForegroundState, DevboxInstanceStatus } from 'generated/graphql'
import {
  devboxSwitcherGroups,
  inDevboxScope,
  matchesDevboxSearch,
  sortDevboxInstances,
  switcherRowShowsStatus,
  toDevboxScope,
} from './devboxInstanceScopes'

const mine = { id: 'a', user: { id: 'me' } }
const theirs = { id: 'b', user: { id: 'them' } }
const ctx = { userId: 'me', favoriteIds: ['b'] }

describe('inDevboxScope', () => {
  it('scopes instances by whose they are', () => {
    const ids = (scope: Parameters<typeof inDevboxScope>[1]) =>
      [mine, theirs]
        .filter((i) => inDevboxScope(i, scope, ctx))
        .map(({ id }) => id)

    expect(ids('all')).toEqual(['a', 'b'])
    expect(ids('yours')).toEqual(['a'])
    expect(ids('favorites')).toEqual(['b'])
  })

  it('falls back to All for a scope no longer offered', () => {
    expect(toDevboxScope('team')).toBe('all')
    expect(toDevboxScope('yours')).toBe('yours')
  })
})

describe('sortDevboxInstances', () => {
  const instances = [
    { id: '1', name: 'brave-otter', lastActivityAt: '2026-12-20T00:00:00Z' },
    { id: '2', name: 'amber-finch', lastActivityAt: '2026-12-21T00:00:00Z' },
  ]
  const ids = (list: { id: string }[]) => list.map(({ id }) => id)

  it('sorts by last activity or by name, either way', () => {
    expect(ids(sortDevboxInstances(instances, 'activity', true))).toEqual([
      '2',
      '1',
    ])
    expect(ids(sortDevboxInstances(instances, 'name', false))).toEqual([
      '2',
      '1',
    ])
    expect(ids(sortDevboxInstances(instances, 'name', true))).toEqual([
      '1',
      '2',
    ])
  })
})

describe('matchesDevboxSearch', () => {
  const instance = {
    name: 'copper-lark',
    shortSummary: 'Moving the cart to the new payments API',
    summary: null,
    user: { name: 'Sam Lee', email: 'sam@example.com' },
  }

  it('finds an instance by name, work or person', () => {
    for (const search of ['lark', 'PAYMENTS', 'sam lee', 'example.com', ' '])
      expect(matchesDevboxSearch(instance, search)).toBe(true)
    expect(matchesDevboxSearch(instance, 'checkout')).toBe(false)
  })
})

describe('devboxSwitcherGroups', () => {
  const instance = (
    id: string,
    lastActivityAt: string,
    extra: { needsReview?: boolean; status?: DevboxInstanceStatus } = {}
  ) => ({
    id,
    lastActivityAt,
    status: DevboxInstanceStatus.Running,
    statusReason: null,
    foregroundState: DevboxForegroundState.Running,
    ...extra,
  })
  const instances = [
    instance('old', '2026-12-18T00:00:00Z'),
    instance('starred', '2026-12-19T00:00:00Z', { needsReview: true }),
    instance('asks', '2026-12-20T00:00:00Z', { needsReview: true }),
    instance('new', '2026-12-21T00:00:00Z'),
    instance('asleep', '2026-12-17T00:00:00Z', {
      status: DevboxInstanceStatus.Suspended,
    }),
    instance('booting', '2026-12-16T00:00:00Z', {
      status: DevboxInstanceStatus.Pending,
    }),
  ]
  const shape = (groups: ReturnType<typeof devboxSwitcherGroups>) =>
    groups.map(({ key, instances }) => [key, instances.map(({ id }) => id)])

  it('lists favorites, then running (what needs review first), then starting, then suspended', () => {
    expect(shape(devboxSwitcherGroups(instances, ['starred']))).toEqual([
      ['favorites', ['starred']],
      ['running', ['asks', 'new', 'old']],
      ['starting', ['booting']],
      ['suspended', ['asleep']],
    ])
  })

  it('skips empty groups', () => {
    expect(
      shape(devboxSwitcherGroups([instances[4]], [])).map(([key]) => key)
    ).toEqual(['suspended'])
  })
})

describe('switcherRowShowsStatus', () => {
  const status = (
    status: DevboxInstanceStatus,
    extra: { needsReview?: boolean; statusReason?: string } = {}
  ) => ({ status, statusReason: null, foregroundState: null, ...extra })

  it("leaves the status to the group header when the row's matches it", () => {
    expect(
      switcherRowShowsStatus('running', status(DevboxInstanceStatus.Running))
    ).toBe(false)
    expect(
      switcherRowShowsStatus(
        'suspended',
        status(DevboxInstanceStatus.Suspended)
      )
    ).toBe(false)
    expect(
      switcherRowShowsStatus('starting', status(DevboxInstanceStatus.Pending))
    ).toBe(false)
    expect(
      switcherRowShowsStatus('ended', status(DevboxInstanceStatus.Completed))
    ).toBe(false)
  })

  it('shows the states a group holds besides its header', () => {
    expect(
      switcherRowShowsStatus(
        'running',
        status(DevboxInstanceStatus.Running, { needsReview: true })
      )
    ).toBe(true)
    expect(
      switcherRowShowsStatus(
        'suspended',
        status(DevboxInstanceStatus.Snapshotting)
      )
    ).toBe(true)
    expect(
      switcherRowShowsStatus('ended', status(DevboxInstanceStatus.Failed))
    ).toBe(true)
    expect(
      switcherRowShowsStatus('ended', status(DevboxInstanceStatus.Cancelled))
    ).toBe(true)
  })

  it('always shows it for favorites, whose header is a star', () => {
    expect(
      switcherRowShowsStatus('favorites', status(DevboxInstanceStatus.Running))
    ).toBe(true)
  })
})
