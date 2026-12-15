import { DevboxThreadKind, DevboxThreadStatus } from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import {
  contextLevel,
  contextShare,
  formatUsageCost,
  hasUsage,
  instanceUsageRows,
  mergeUsageThreads,
  usageCost,
  usageSummary,
  usageTotals,
} from './devboxUsage'

const thread = (
  id: string,
  usage: Record<string, unknown> | null,
  rest: Record<string, unknown> = {}
) => ({
  id,
  kind: DevboxThreadKind.Thread,
  title: id,
  agentTitle: null,
  usage,
  ...rest,
})

describe('contextShare', () => {
  it('is unknown until the agent reports a window size', () => {
    expect(contextShare(null)).toBeNull()
    expect(contextShare({ contextUsed: 10 })).toBeNull()
    expect(contextLevel({ contextUsed: 10 })).toBe('none')
  })

  it('is the used part of the window, capped at full', () => {
    expect(contextShare({ contextUsed: 0, contextSize: 200 })).toBe(0)
    expect(contextShare({ contextUsed: 50, contextSize: 200 })).toBe(0.25)
    expect(contextShare({ contextUsed: 500, contextSize: 200 })).toBe(1)
  })

  it('warns as the window fills', () => {
    expect(contextLevel({ contextUsed: 50, contextSize: 200 })).toBe('ok')
    expect(contextLevel({ contextUsed: 150, contextSize: 200 })).toBe('high')
    expect(contextLevel({ contextUsed: 190, contextSize: 200 })).toBe('full')
  })
})

describe('usageSummary', () => {
  it('says so when nothing was reported', () => {
    expect(hasUsage(null)).toBe(false)
    expect(usageSummary({ totalTokens: 0, totalCost: 0 })).toBe(
      'No usage reported yet'
    )
  })

  it('lists context, tokens and cost, leaving out what is missing', () => {
    expect(
      usageSummary({
        contextUsed: 84_000,
        contextSize: 200_000,
        totalTokens: 128_000,
        totalCost: 1.37,
      })
    ).toBe('Context: 42% · 128K tokens · $1.37')
    expect(usageSummary({ totalTokens: 128_000 })).toBe('128K tokens')
  })
})

describe('formatUsageCost', () => {
  it('treats an unpriced session as having no cost', () => {
    expect(usageCost({ totalCost: 0 })).toBeNull()
    expect(formatUsageCost(null)).toBeUndefined()
  })

  it('falls back to dollars for a currency it does not know', () => {
    expect(formatUsageCost(2, 'EUR')).toBe('€2.00')
    expect(formatUsageCost(2, 'not a currency')).toBe('$2.00')
  })
})

describe('instanceUsageRows', () => {
  it('nests subagents under their thread and skips sessions without usage', () => {
    const rows = instanceUsageRows([
      thread(
        'sub',
        { totalTokens: 22_000 },
        { kind: DevboxThreadKind.Subagent, parent: { id: 'main' } }
      ),
      thread('main', { totalTokens: 128_000, totalCost: 1.37 }),
      thread('quiet', null),
      thread('other', { inputTokens: 1_000, outputTokens: 2_000 }),
    ])

    expect(
      rows.map(({ id, depth, tokens, cost }) => [id, depth, tokens, cost])
    ).toEqual([
      ['main', 0, 128_000, 1.37],
      ['sub', 1, 22_000, null],
      ['other', 0, 3_000, null],
    ])
    expect(usageTotals(rows)).toEqual({ tokens: 153_000, cost: 1.37 })
  })

  it('keeps a subagent whose parent is gone or silent at the top level', () => {
    const rows = instanceUsageRows([
      thread('orphan', { totalTokens: 5_000 }, { parent: { id: 'missing' } }),
      thread('silent', null),
      thread('child', { totalTokens: 7_000 }, { parent: { id: 'silent' } }),
    ])

    expect(rows.map((r) => [r.id, r.depth])).toEqual([
      ['orphan', 0],
      ['child', 0],
    ])
    expect(usageTotals(rows).cost).toBeNull()
  })
})

describe('mergeUsageThreads', () => {
  it('keeps deleted sessions in the totals, taking live rows over stale ones', () => {
    const live = [thread('main', { totalTokens: 200 })]
    const all = [
      thread('main', { totalTokens: 100 }),
      thread(
        'gone',
        { totalTokens: 50, totalCost: 0.5 },
        { status: DevboxThreadStatus.Deleted }
      ),
    ]
    const rows = instanceUsageRows(mergeUsageThreads(live, all))

    expect(
      rows.map(({ id, tokens, deleted }) => [id, tokens, deleted])
    ).toEqual([
      ['main', 200, false],
      ['gone', 50, true],
    ])
    expect(usageTotals(rows)).toEqual({ tokens: 250, cost: 0.5 })
  })

  it('is just the live list until the usage query answers', () => {
    expect(mergeUsageThreads([thread('main', null)], undefined)).toHaveLength(1)
  })
})
