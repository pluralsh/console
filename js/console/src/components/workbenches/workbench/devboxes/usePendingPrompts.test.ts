import { act, renderHook } from '@testing-library/react'
import { describe, expect, it } from 'vitest'

import { heldFirstPrompt, holdFirstPrompt } from './devboxPendingPrompts'
import { usePendingPrompts } from './usePendingPrompts'

const send = () => Promise.resolve()

describe('usePendingPrompts', () => {
  it("holds a new thread's first prompt until its message arrives, not just until it leaves the queue", () => {
    holdFirstPrompt({
      threadId: 't1',
      promptId: 'p1',
      text: 'fix the build',
      files: [],
      state: 'sent',
    })
    const { result } = renderHook(() => usePendingPrompts('t1', send))
    expect(result.current.pending.map((p) => p.promptId)).toEqual(['p1'])

    // the box shows it on the queue, then takes it off before its message exists
    act(() => result.current.settle(new Set(), new Set(['p1'])))
    act(() => result.current.settle(new Set(), new Set()))
    expect(result.current.pending.map((p) => p.promptId)).toEqual(['p1'])

    act(() => result.current.settle(new Set(['p1']), new Set()))
    expect(result.current.pending).toEqual([])
    expect(heldFirstPrompt('t1')).toBeUndefined()
  })

  it("picks up the first prompt of a thread it's switched to", () => {
    const { result, rerender } = renderHook(
      ({ threadId }) => usePendingPrompts(threadId, send),
      { initialProps: { threadId: 'other' } }
    )
    expect(result.current.pending).toEqual([])
    holdFirstPrompt({
      threadId: 't2',
      promptId: 'p2',
      text: 'hi',
      files: [],
      state: 'sent',
    })
    rerender({ threadId: 't2' })
    expect(result.current.pending.map((p) => p.promptId)).toEqual(['p2'])
  })
})
