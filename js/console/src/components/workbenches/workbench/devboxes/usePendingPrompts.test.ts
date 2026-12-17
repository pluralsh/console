import { act, renderHook } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'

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

it('keeps unsent text and files while a missing session blocks send and retry', async () => {
  const request = vi.fn().mockRejectedValue(new Error('not found'))
  const file = new File(['a'], 'notes.txt')
  const { result, rerender } = renderHook(
    (missing: boolean) => usePendingPrompts('lost', request, missing),
    { initialProps: false }
  )
  await act(async () => result.current.submit('finish this', [file]))
  const [failed] = result.current.pending
  expect(failed.state).toBe('failed')
  rerender(true)
  act(() => {
    result.current.lookup.retry(failed.promptId)
    result.current.submit('blocked', [])
  })
  expect(request).toHaveBeenCalledTimes(1)
  expect(result.current.pending).toEqual([failed])
  expect(failed.text).toBe('finish this')
  expect(failed.files).toEqual([file])
  rerender(false)
  await act(async () => result.current.lookup.retry(failed.promptId))
  expect(request).toHaveBeenCalledTimes(2)
})

it('retains failed and unechoed prompts across remount until settled or dismissed', async () => {
  const request = vi
    .fn()
    .mockRejectedValueOnce(new Error('offline'))
    .mockResolvedValueOnce(null)
  const first = renderHook(() => usePendingPrompts('remount', request))
  await act(async () => first.result.current.submit('failed', []))
  await act(async () => first.result.current.submit('unechoed', []))
  first.unmount()
  const restored = renderHook(() => usePendingPrompts('remount', request, true))
  const [failed, sent] = restored.result.current.pending
  expect([failed.text, sent.text]).toEqual(['failed', 'unechoed'])
  act(() => {
    restored.result.current.lookup.dismiss(failed.promptId)
    restored.result.current.settle(new Set([sent.promptId]), new Set())
  })
  restored.unmount()
  expect(
    renderHook(() => usePendingPrompts('remount', request, true)).result.current
      .pending
  ).toEqual([])
  expect(request).toHaveBeenCalledTimes(2)
})
