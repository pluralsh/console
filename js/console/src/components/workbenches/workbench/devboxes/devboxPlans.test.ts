import { DevboxEntityFragment } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  extractPlans,
  isPlanPath,
  planNameFromPath,
  planTitleFromText,
} from './devboxPlans'
import { publishDevboxPlans } from './devboxPlansStore'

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

describe('plans store', () => {
  it('keeps unchanged arrays so subscribers stay still', () => {
    const a = [{ path: '/p.md', title: 'P' }]
    publishDevboxPlans('i', { s: a })
    publishDevboxPlans('i', { s: [{ path: '/p.md', title: 'P' }] })
    publishDevboxPlans(null, {})
  })
})
