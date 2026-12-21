import { describe, expect, it } from 'vitest'

import { inDevboxScope, matchesDevboxSearch } from './devboxInstanceScopes'

const mine = { id: 'a', agentRunId: null, user: { id: 'me' } }
const theirs = { id: 'b', agentRunId: null, user: { id: 'them' } }
const fromJob = { id: 'c', agentRunId: 'run-1', user: { id: 'me' } }
const ctx = { userId: 'me', favoriteIds: ['b'] }

describe('inDevboxScope', () => {
  it('scopes instances by whose they are and where they came from', () => {
    const ids = (scope: Parameters<typeof inDevboxScope>[1]) =>
      [mine, theirs, fromJob]
        .filter((i) => inDevboxScope(i, scope, ctx))
        .map(({ id }) => id)

    expect(ids('yours')).toEqual(['a', 'c'])
    expect(ids('team')).toEqual(['b'])
    expect(ids('jobs')).toEqual(['c'])
    expect(ids('favorites')).toEqual(['b'])
    expect(ids('all')).toEqual(['a', 'b', 'c'])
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
