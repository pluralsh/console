import { renderHook } from '@testing-library/react'
import { DevboxAgentType, DevboxInstanceFragment } from 'generated/graphql'
import { describe, expect, it, vi } from 'vitest'

import { heldFirstPrompt } from './devboxPendingPrompts'
import { useStartDevboxThread } from './useStartDevboxThread'

const create = vi.fn()
const prompt = vi.fn()

vi.mock('generated/graphql', async (importOriginal) => ({
  ...(await importOriginal<typeof import('generated/graphql')>()),
  useCreateDevboxThreadMutation: () => [create, { loading: false }],
  usePromptDevboxThreadMutation: () => [prompt, { loading: false }],
}))

const instance = { id: 'i1' } as DevboxInstanceFragment
const queued = (promptId: string) => ({
  promptId,
  text: 'fix the build',
  attachments: [],
  queuedAt: null,
})

describe('useStartDevboxThread', () => {
  it('holds the first prompt under the id the server gave it, sending none of its own', async () => {
    create.mockResolvedValue({
      data: {
        createDevboxThread: { id: 't1', queuedPrompts: [queued('server-p1')] },
      },
    })
    const { result } = renderHook(() => useStartDevboxThread(instance))

    await result.current.start({
      agent: DevboxAgentType.Claude,
      text: 'fix the build',
    })

    expect(create.mock.calls[0][0].variables.attributes).toEqual({
      agent: DevboxAgentType.Claude,
      prompt: 'fix the build',
    })
    expect(heldFirstPrompt('t1')).toMatchObject({
      promptId: 'server-p1',
      text: 'fix the build',
      first: true,
    })
  })

  it('holds nothing when the box answers with the session already started', async () => {
    create.mockResolvedValue({
      data: { createDevboxThread: { id: 't2', queuedPrompts: [] } },
    })
    const { result } = renderHook(() => useStartDevboxThread(instance))

    await result.current.start({ agent: DevboxAgentType.Claude, text: 'hi' })

    expect(heldFirstPrompt('t2')).toBeUndefined()
  })

  it('takes the id from the prompt call when the first prompt has attachments', async () => {
    create.mockResolvedValue({
      data: { createDevboxThread: { id: 't3', queuedPrompts: [] } },
    })
    prompt.mockResolvedValue({
      data: {
        promptDevboxThread: { id: 't3', queuedPrompts: [queued('server-p3')] },
      },
    })
    const { result } = renderHook(() => useStartDevboxThread(instance))
    const file = new File(['log'], 'log.txt')

    await result.current.start({
      agent: DevboxAgentType.Claude,
      text: 'read this',
      files: [file],
    })

    expect(prompt.mock.calls[0][0].variables).not.toHaveProperty('promptId')
    expect(heldFirstPrompt('t3')).toMatchObject({
      promptId: 'server-p3',
      files: [file],
    })
  })
})
