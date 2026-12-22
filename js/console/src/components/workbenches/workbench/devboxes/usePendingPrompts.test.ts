import { act, renderHook } from '@testing-library/react'
import { useEffect } from 'react'
import { describe, expect, it, vi } from 'vitest'

import { heldFirstPrompt, holdFirstPrompt } from './devboxPendingPrompts'
import { usePendingPrompts } from './usePendingPrompts'

const send = () => Promise.resolve()

describe('usePendingPrompts', () => {
  it('trusts an echoed message when the mutation response was lost', async () => {
    const request = vi.fn().mockRejectedValue(new Error('offline'))
    const { result } = renderHook(() =>
      usePendingPrompts('lost-response', request)
    )
    await act(async () => result.current.submit('already delivered', []))
    const [failed] = result.current.pending
    act(() => result.current.settle(new Set([failed.promptId]), new Set()))
    expect(result.current.pending).toEqual([])
  })

  it('drops old sent prompts beyond the newest page but keeps new ones', async () => {
    const first = renderHook(() => usePendingPrompts('paged', send))
    await act(async () => first.result.current.submit('old', []))
    first.unmount()
    const missing = renderHook(() => usePendingPrompts('paged', send, true))
    act(() => missing.result.current.settle(new Set(), new Set(), true))
    expect(missing.result.current.pending[0].text).toBe('old')
    missing.unmount()
    const { result } = renderHook(() => usePendingPrompts('paged', send))
    await act(async () => result.current.submit('new', []))
    act(() => result.current.settle(new Set(), new Set(), true))
    expect(result.current.pending.map((p) => p.text)).toEqual(['new'])
  })

  it('keeps a send that fails after leaving the chat available for recovery', async () => {
    const request = Promise.withResolvers<void>()
    const file = new File(['work'], 'work.txt')
    const first = renderHook(() =>
      usePendingPrompts('away', () => request.promise)
    )
    act(() => first.result.current.submit('finish this', [file]))
    const [prompt] = first.result.current.pending
    first.unmount()

    await act(async () => request.reject(new Error('offline')))
    const other = renderHook(() => usePendingPrompts('elsewhere', send))
    expect(other.result.current.pending).toEqual([])
    const restored = renderHook(() => usePendingPrompts('away', send, true))
    expect(restored.result.current.pending).toEqual([
      { ...prompt, state: 'failed', error: 'offline' },
    ])
    expect(restored.result.current.pending[0].files[0]).toBe(file)
  })

  it('updates a reopened chat when a retry fails and settles a later success', async () => {
    const retry = Promise.withResolvers<void>()
    const request = vi
      .fn()
      .mockRejectedValueOnce(new Error('offline'))
      .mockReturnValueOnce(retry.promise)
      .mockResolvedValueOnce(null)
    const file = new File(['work'], 'work.txt')
    const first = renderHook(() => usePendingPrompts('retry', request))
    await act(async () => first.result.current.submit('try again', [file]))
    const [failed] = first.result.current.pending
    act(() => first.result.current.lookup.retry(failed.promptId))
    first.unmount()

    const { result, unmount } = renderHook(() =>
      usePendingPrompts('retry', request)
    )
    expect(result.current.lookup.get(failed.promptId)?.state).toBe('sending')
    await act(async () => retry.reject(new Error('still offline')))
    expect(result.current.pending).toEqual([
      { ...failed, error: 'still offline' },
    ])
    await act(async () => result.current.lookup.retry(failed.promptId))
    expect(request).toHaveBeenCalledTimes(3)
    expect(request.mock.calls[2][0].files[0]).toBe(file)
    expect(result.current.lookup.get(failed.promptId)?.state).toBe('sent')
    act(() => result.current.settle(new Set(), new Set([failed.promptId])))
    unmount()
    expect(
      renderHook(() => usePendingPrompts('retry', request)).result.current
        .pending
    ).toEqual([])
  })

  it('settles an early echo after reopening without losing a newer failure', async () => {
    const request = Promise.withResolvers<void>()
    const first = renderHook(() =>
      usePendingPrompts('early-echo', () => request.promise)
    )
    act(() => first.result.current.submit('first', []))
    const [prompt] = first.result.current.pending
    first.unmount()

    const echoed = new Set([prompt.promptId])
    const fail = vi.fn().mockRejectedValue(new Error('offline'))
    const { result } = renderHook(() => {
      const prompts = usePendingPrompts('early-echo', fail)
      const { settle } = prompts
      useEffect(() => settle(echoed, new Set()), [settle])
      return prompts
    })
    await act(async () => result.current.submit('second', []))
    expect(result.current.pending.map((p) => p.state)).toEqual(['failed'])
    await act(async () => request.resolve())
    expect(result.current.pending).toMatchObject([
      { text: 'second', state: 'failed' },
    ])
  })

  it('ignores a late failure after dismissal without replacing other prompts', async () => {
    const request = Promise.withResolvers<void>()
    const send = vi
      .fn()
      .mockReturnValueOnce(request.promise)
      .mockResolvedValue(null)
    const { result } = renderHook(() => usePendingPrompts('dismiss', send))
    act(() => result.current.submit('dismiss me', []))
    const [first] = result.current.pending
    await act(async () => result.current.submit('keep me', []))
    act(() => result.current.lookup.dismiss(first.promptId))
    const remaining = result.current.pending
    expect(remaining).toMatchObject([{ text: 'keep me' }])
    await act(async () => request.reject(new Error('offline')))
    expect(result.current.pending).toBe(remaining)
  })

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
