import { DevboxEntityFragment, DevboxEntityType } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  isPendingEntity,
  PendingPrompt,
  settledPromptIds,
  withPendingPrompts,
} from './devboxPendingPrompts'
import { patchEntity } from './devboxTimeline'

const thread = { id: 't1', sessionId: 's1', queuedPrompts: [] }

const pending = (promptId: string, text = 'hello'): PendingPrompt => ({
  threadId: 't1',
  promptId,
  text,
  files: [],
  state: 'sending',
})

const userMessage = (id: string, promptId: string): DevboxEntityFragment => ({
  id,
  sessionId: 's1',
  type: DevboxEntityType.UserMessage,
  position: 1,
  message: { messageId: id, promptId, content: [] },
})

describe('withPendingPrompts', () => {
  it('appends an unsent prompt as a user message', () => {
    const out = withPendingPrompts(thread, [], [pending('p1', 'ship it')])
    expect(out).toHaveLength(1)
    expect(isPendingEntity(out[0])).toBe(true)
    expect(out[0].type).toBe(DevboxEntityType.UserMessage)
    expect(out[0].message?.promptId).toBe('p1')
    expect(out[0].message?.content?.[0]).toMatchObject({ text: 'ship it' })
  })

  it('keeps the transcript untouched when nothing is pending', () => {
    const entities = [userMessage('m1', 'p0')]
    expect(withPendingPrompts(thread, entities, [])).toBe(entities)
  })

  it('drops a prompt once the box shows its message', () => {
    const entities = [userMessage('prompt-p1', 'p1')]
    const out = withPendingPrompts(thread, entities, [pending('p1')])
    expect(out).toBe(entities)
  })

  it('drops a prompt that went on the queue shelf', () => {
    const queued = {
      ...thread,
      queuedPrompts: [{ promptId: 'p1', text: 'hello' }],
    }
    expect(withPendingPrompts(queued, [], [pending('p1')])).toEqual([])
  })

  it('keeps unmatched prompts, in the order they were sent', () => {
    const entities = [userMessage('prompt-p1', 'p1')]
    const out = withPendingPrompts(thread, entities, [
      pending('p1'),
      pending('p2'),
      pending('p3'),
    ])
    expect(out.map((e) => e.id)).toEqual([
      'prompt-p1',
      'pending-p2',
      'pending-p3',
    ])
  })

  it('lists attachments as resource links', () => {
    const file = new File(['x'], 'notes.txt')
    const out = withPendingPrompts(
      thread,
      [],
      [{ ...pending('p1'), files: [file] }]
    )
    expect(out[0].message?.content?.[1]).toMatchObject({
      __typename: 'DevboxResourceLinkContent',
      name: 'notes.txt',
    })
  })
})

describe('settledPromptIds', () => {
  it('collects prompt ids from user messages and the queue', () => {
    const ids = settledPromptIds({ queuedPrompts: [{ promptId: 'q1' }] }, [
      userMessage('m1', 'p1'),
      { ...userMessage('m2', 'agent'), type: DevboxEntityType.AgentMessage },
    ])
    expect([...ids].sort()).toEqual(['p1', 'q1'])
  })
})

describe('a live user message', () => {
  // what the box streams for a prompt it starts: its message id, never the prompt id
  const streamed = patchEntity(
    {
      id: 'prompt-p1',
      sessionId: 's1',
      type: DevboxEntityType.UserMessage,
      position: 4,
    },
    {
      sessionUpdate: 'user_message',
      messageId: 'prompt-p1',
      content: [{ type: 'text', text: 'hello' }],
    }
  )

  it('settles the prompt it was sent as, without a prompt id', () => {
    expect(streamed.message?.promptId).toBeUndefined()
    expect([...settledPromptIds(thread, [streamed])]).toEqual(['p1'])
    expect(
      withPendingPrompts(thread, [streamed], [pending('p1')]).filter(
        isPendingEntity
      )
    ).toHaveLength(0)
  })

  it('leaves other prompts waiting', () => {
    expect(
      withPendingPrompts(thread, [streamed], [pending('p2')]).filter(
        isPendingEntity
      )
    ).toHaveLength(1)
  })
})
