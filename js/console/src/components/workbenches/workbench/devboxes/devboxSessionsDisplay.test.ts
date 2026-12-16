import {
  DevboxAgentType,
  DevboxThreadStage,
  SortDirection,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  ALL_SESSION_STAGES,
  arrangeSessions,
  DEFAULT_SESSIONS_DISPLAY,
  hasSessionFilters,
  resetSessionFilters,
  sessionFilterEmptyKind,
  toggleStageChip,
  toSessionsView,
  withSessionsView,
} from './devboxSessionsDisplay'
import { DevboxThreadNode } from './devboxThreads'

const { Completed, NeedsReview, Running } = DevboxThreadStage
const { Claude, Codex } = DevboxAgentType

const session = (
  id: string,
  title: string,
  stage: DevboxThreadStage,
  agent: DevboxAgentType
) => ({ id, title, stage, agent, children: [] }) as unknown as DevboxThreadNode

// latest activity first
const tree = [
  session('1', 'Banana', Completed, Claude),
  session('2', 'Cherry', Running, Codex),
  session('3', 'Apple', NeedsReview, Claude),
]
const ids = (
  overrides: Partial<typeof DEFAULT_SESSIONS_DISPLAY> = {},
  ended = false
) =>
  arrangeSessions(
    tree,
    { ...DEFAULT_SESSIONS_DISPLAY, ...overrides },
    ended
  ).map((t) => t.id)

describe('arrangeSessions', () => {
  it('keeps latest activity first by default', () =>
    expect(ids()).toEqual(['1', '2', '3']))

  it('sorts both ways', () => {
    const { Asc, Desc } = SortDirection
    expect(ids({ direction: Asc })).toEqual(['3', '2', '1'])
    expect(ids({ sort: 'title', direction: Asc })).toEqual(['3', '1', '2'])
    expect(ids({ sort: 'title', direction: Desc })).toEqual(['2', '1', '3'])
  })

  it('filters by status and agent together', () => {
    expect(ids({ stages: [NeedsReview, Running] })).toEqual(['2', '3'])
    expect(ids({ stages: [NeedsReview, Running], agents: [Claude] })).toEqual([
      '3',
    ])
  })

  it("ignores the status filter once the instance has ended, as it isn't shown", () =>
    expect(ids({ stages: [Running] }, true)).toEqual(['1', '2', '3']))
})

describe('session filters', () => {
  const only = (stages: DevboxThreadStage[]) => ({
    ...DEFAULT_SESSIONS_DISPLAY,
    stages,
  })

  it('narrows to the first chip picked, and back to all after the last', () => {
    expect(toggleStageChip(ALL_SESSION_STAGES, Running)).toEqual([Running])
    expect(toggleStageChip([Running], Completed)).toEqual([Running, Completed])
    expect(toggleStageChip([Running], Running)).toEqual(ALL_SESSION_STAGES)
  })

  it('knows when they narrow the list, and resets them', () => {
    expect(hasSessionFilters(DEFAULT_SESSIONS_DISPLAY, false)).toBe(false)
    expect(hasSessionFilters(only([Running]), false)).toBe(true)
    expect(hasSessionFilters(only([Running]), true)).toBe(false)
    expect(hasSessionFilters(resetSessionFilters(only([Running])), false)).toBe(
      false
    )
  })

  it('names the filter with nothing selected', () => {
    expect(sessionFilterEmptyKind(only([]), tree, false)).toBe('statuses')
    expect(
      sessionFilterEmptyKind(
        { ...DEFAULT_SESSIONS_DISPLAY, agents: [DevboxAgentType.Pi] },
        tree,
        false
      )
    ).toBe('agents')
    expect(sessionFilterEmptyKind(DEFAULT_SESSIONS_DISPLAY, tree, false)).toBe(
      null
    )
  })
})

describe('the view in the URL', () => {
  const view = (query: string) => toSessionsView(new URLSearchParams(query))
  const switched = (query: string, to: 'list' | 'board' | 'details') =>
    `${withSessionsView(new URLSearchParams(query), to)}`

  it('opens an instance on its sessions list', () => {
    expect(view('')).toBe('list')
    expect(view('display=nonsense')).toBe('list')
  })

  it('opens a link to a session, or to something in one, on it', () => {
    expect(view('thread=t1')).toBe('details')
    expect(view('tab=prs')).toBe('details')
    expect(view('file=%2Fa.ts')).toBe('details')
  })

  it('shows the view it names over the session it has', () => {
    expect(view('thread=t1&display=board')).toBe('board')
    expect(view('display=details')).toBe('details')
  })

  it('switches views, keeping the session', () => {
    expect(switched('thread=t1', 'list')).toBe('thread=t1&display=list')
    expect(switched('thread=t1&display=list', 'details')).toBe('thread=t1')
    expect(switched('', 'details')).toBe('display=details')
  })
})
