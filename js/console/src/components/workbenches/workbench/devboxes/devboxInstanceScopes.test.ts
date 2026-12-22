import { describe, expect, it } from 'vitest'

import {
  inDevboxScope,
  matchesDevboxSearch,
  sortDevboxInstances,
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
