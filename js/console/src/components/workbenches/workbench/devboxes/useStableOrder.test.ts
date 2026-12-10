import { act, renderHook } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import { useStableOrder } from './useStableOrder'

const items = (...ids: string[]) => ids.map((id) => ({ id, n: 0 }))
const ids = (list: { id: string }[]) => list.map((i) => i.id).join('')

describe('useStableOrder', () => {
  beforeEach(() => {
    vi.useFakeTimers()
  })
  afterEach(() => {
    vi.useRealTimers()
  })

  const render = (initial: string[]) =>
    renderHook(({ list }) => useStableOrder(list), {
      initialProps: { list: items(...initial) },
    })

  it('holds the order while two items keep trading places', () => {
    const { result, rerender } = render(['a', 'b'])
    for (let i = 0; i < 20; i++) {
      rerender({ list: items(...(i % 2 ? ['a', 'b'] : ['b', 'a'])) })
      act(() => {
        vi.advanceTimersByTime(2_000)
      })
    }
    // 40s of flipping, and the max wait hasn't passed for the last order
    expect(ids(result.current)).toBe('ab')
  })

  it('applies a new order once it has held still', () => {
    const { result, rerender } = render(['a', 'b'])
    rerender({ list: items('b', 'a') })
    expect(ids(result.current)).toBe('ab')
    act(() => {
      vi.advanceTimersByTime(15_000)
    })
    expect(ids(result.current)).toBe('ba')
  })

  it('applies a constantly changing order after the max wait', () => {
    const { result, rerender } = render(['a', 'b', 'c'])
    for (let i = 0; i < 40; i++) {
      rerender({ list: items(...(i % 2 ? ['b', 'a', 'c'] : ['b', 'c', 'a'])) })
      act(() => {
        vi.advanceTimersByTime(5_000)
      })
    }
    expect(ids(result.current)[0]).toBe('b')
  })

  it('shows arrivals on top and drops removals at once, with current data', () => {
    const { result, rerender } = render(['a', 'b'])
    rerender({ list: [{ id: 'c', n: 1 }, ...items('a', 'b')] })
    expect(ids(result.current)).toBe('cab')
    rerender({ list: [{ id: 'c', n: 2 }, ...items('b')] })
    expect(ids(result.current)).toBe('cb')
    expect(result.current[0].n).toBe(2)
  })
})
