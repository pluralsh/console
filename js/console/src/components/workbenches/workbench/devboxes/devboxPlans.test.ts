import { act, renderHook } from '@testing-library/react'
import { DevboxEntityFragment } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  extractPlans,
  isPlanPath,
  planNameFromPath,
  planTitleFromText,
} from './devboxPlans'
import { publishDevboxPlans, useDevboxPlans } from './devboxPlansStore'

const entity = (
  id: string,
  fields: Partial<DevboxEntityFragment>
): DevboxEntityFragment =>
  ({
    id,
    createdAt: `2026-12-13T00:00:0${id}Z`,
    updatedAt: `2026-12-13T00:00:0${id}Z`,
    ...fields,
  }) as DevboxEntityFragment

describe('isPlanPath', () => {
  it.each([
    '/home/dev/.claude/plans/humble-otter.md',
    '/home/dev/.threads/t1/console/.opencode/plans/1700-fix.md',
    '/home/dev/.local/share/opencode/plans/1700-fix.md',
    '/home/dev/.gemini/tmp/abc123/plans/plan.md',
    '/home/dev/.threads/t1/.plans/plan.md',
  ])('knows %s', (path) => expect(isPlanPath(path)).toBe(true))

  it.each([
    '/home/dev/console/README.md',
    '/home/dev/.claude/plans/notes.txt',
    '/home/dev/.claude/settings.json',
    null,
  ])('ignores %s', (path) => expect(isPlanPath(path)).toBe(false))
})

describe('plan names', () => {
  it('humanizes a file name', () => {
    expect(planNameFromPath('/x/1700000-token-federation.md')).toBe(
      'token federation'
    )
    expect(planNameFromPath('/x/humble_otter.md')).toBe('humble otter')
  })

  it('titles from the first heading', () => {
    expect(planTitleFromText('\n# Token federation\n\nbody')).toBe(
      'Token federation'
    )
    expect(planTitleFromText('')).toBeNull()
  })
})

describe('extractPlans', () => {
  it('finds plans written by tool calls, newest touched first', () => {
    const plans = extractPlans([
      entity('1', {
        toolCall: {
          toolCallId: 'a',
          locations: [{ path: '/home/dev/.claude/plans/a.md' }],
          rawInput: {
            file_path: '/home/dev/.claude/plans/a.md',
            content: '# Plan A\nx',
          },
        },
      } as Partial<DevboxEntityFragment>),
      entity('2', {
        toolCall: {
          toolCallId: 'b',
          content: [
            {
              type: 'DIFF',
              path: '/home/dev/.gemini/tmp/p/plans/b.md',
              newText: '# Plan B',
            },
          ],
        },
      } as unknown as Partial<DevboxEntityFragment>),
      entity('3', {
        toolCall: {
          toolCallId: 'c',
          locations: [{ path: '/home/dev/console/main.go' }],
        },
      } as Partial<DevboxEntityFragment>),
      entity('4', {
        toolCall: {
          toolCallId: 'd',
          locations: [{ path: '/home/dev/.claude/plans/a.md' }],
        },
      } as Partial<DevboxEntityFragment>),
    ])
    expect(plans.map((p) => [p.path, p.title])).toEqual([
      ['/home/dev/.claude/plans/a.md', 'Plan A'],
      ['/home/dev/.gemini/tmp/p/plans/b.md', 'Plan B'],
    ])
  })

  it('finds plans a message linked, with their title', () => {
    const plans = extractPlans([
      entity('1', {
        message: {
          content: [
            {
              type: 'TEXT',
              text: 'See <plrl-devbox-plan path="/home/dev/.threads/t/.plans/p.md" title="Rollout"></plrl-devbox-plan>',
            },
          ],
        },
      } as unknown as Partial<DevboxEntityFragment>),
    ])
    expect(plans).toHaveLength(1)
    expect(plans[0]).toMatchObject({
      path: '/home/dev/.threads/t/.plans/p.md',
      title: 'Rollout',
    })
  })

  it('finds nothing in a thread without plans', () => {
    expect(extractPlans(undefined)).toEqual([])
    expect(extractPlans([entity('1', {})])).toEqual([])
  })
})

describe('plan tag spellings', () => {
  const mention = (text: string) =>
    extractPlans([
      entity('1', {
        message: { content: [{ type: 'TEXT', text }] },
      } as unknown as Partial<DevboxEntityFragment>),
    ])

  it('reads attributes in any order, with either quote', () => {
    expect(
      mention(
        `<plrl-devbox-plan title='Order' path='/h/.claude/plans/a.md'></plrl-devbox-plan>`
      )
    ).toMatchObject([{ path: '/h/.claude/plans/a.md', title: 'Order' }])
    expect(
      mention('<plrl-devbox-plan path="/h/.claude/plans/b.md" />')
    ).toMatchObject([{ path: '/h/.claude/plans/b.md', title: 'b' }])
  })

  it('decodes entities the way the renderer does', () => {
    expect(
      mention(
        '<plrl-devbox-plan path="/h/.claude/plans/a&amp;b.md" title="R&amp;D &quot;x&quot;"></plrl-devbox-plan>'
      )
    ).toMatchObject([{ path: '/h/.claude/plans/a&b.md', title: 'R&D "x"' }])
  })

  it('skips a tag without a path', () => {
    expect(mention('<plrl-devbox-plan title="x"></plrl-devbox-plan>')).toEqual(
      []
    )
  })
})

describe('plans store', () => {
  it('keeps unchanged arrays, updates changed ones, and clears', () => {
    publishDevboxPlans('i', { s: [{ path: '/p.md', title: 'P' }] })
    const { result } = renderHook(() => useDevboxPlans('i', 's'))
    const first = result.current
    expect(first).toEqual([{ path: '/p.md', title: 'P' }])

    act(() => publishDevboxPlans('i', { s: [{ path: '/p.md', title: 'P' }] }))
    expect(result.current).toBe(first)

    act(() =>
      publishDevboxPlans('i', {
        s: [
          { path: '/q.md', title: 'Q' },
          { path: '/p.md', title: 'P' },
        ],
      })
    )
    expect(result.current.map((p) => p.path)).toEqual(['/q.md', '/p.md'])

    // another instance's plans are never shown
    expect(
      renderHook(() => useDevboxPlans('other', 's')).result.current
    ).toEqual([])

    act(() => publishDevboxPlans(null, {}))
    expect(result.current).toEqual([])
  })
})
