import {
  DevboxContentBlockType,
  DevboxEntityFragment,
  DevboxEntityType,
  DevboxThreadKind,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import { openingTranscript } from './DevboxThreadPane'

const queued = [
  { promptId: 'p1', text: 'fix the build', attachments: ['log.txt'] },
]
const thread = (
  sessionId: Nullable<string>,
  kind = DevboxThreadKind.Thread
) => ({
  id: 't1',
  kind,
  sessionId,
  queuedPrompts: queued,
  entityCount: 0 as Nullable<number>,
})
const loaded = { loaded: true, hasMore: false }
const said: DevboxEntityFragment = {
  id: 'm1',
  sessionId: 's1',
  type: DevboxEntityType.AgentMessage,
  position: '1',
  revision: '1',
  settled: true,
}

describe('openingTranscript', () => {
  it("shows a starting thread's first prompt as its first message, not on the queue", () => {
    const { opening, entities } = openingTranscript(thread(null), undefined, [])
    expect(opening).toBe(true)
    expect(entities).toHaveLength(1)
    expect(entities[0].type).toBe(DevboxEntityType.UserMessage)
    // typed, so the transcript renders them as text and a link rather than raw JSON
    expect(entities[0].message?.content).toEqual([
      {
        __typename: 'DevboxTextContent',
        type: DevboxContentBlockType.Text,
        text: 'fix the build',
      },
      {
        __typename: 'DevboxResourceLinkContent',
        type: DevboxContentBlockType.ResourceLink,
        uri: 'log.txt',
        name: 'log.txt',
      },
    ])
  })

  it('keeps showing it once the session exists, until the turn starts', () => {
    expect(openingTranscript(thread('s1'), loaded, []).opening).toBe(true)
    // still loading the page of a thread with entities: its queue isn't the opening
    expect(
      openingTranscript(
        { ...thread('s1'), entityCount: 12 },
        { loaded: false, hasMore: false },
        []
      ).opening
    ).toBe(false)
  })

  it('holds the prompt while a new thread loads its first page, rather than flashing a skeleton', () => {
    expect(
      openingTranscript(thread('s1'), { loaded: false, hasMore: false }, [])
        .entities
    ).toHaveLength(1)
    expect(openingTranscript(thread('s1'), undefined, []).opening).toBe(true)
  })

  it('leaves prompts behind a turn on the queue', () => {
    const { opening, entities } = openingTranscript(thread('s1'), loaded, [
      said,
    ])
    expect(opening).toBe(false)
    expect(entities).toEqual([said])
  })

  it('leaves subagents alone', () => {
    expect(
      openingTranscript(thread(null, DevboxThreadKind.Subagent), undefined, [])
        .opening
    ).toBe(false)
  })
})
