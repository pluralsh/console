import { afterEach, describe, expect, it } from 'vitest'

import { lastDevboxThread, rememberDevboxThread } from './devboxLastThread'

describe('devboxLastThread', () => {
  afterEach(() => localStorage.clear())

  it('remembers the thread last open in each instance', () => {
    rememberDevboxThread('box-a', 'thread-1')
    rememberDevboxThread('box-b', 'thread-2')
    rememberDevboxThread('box-a', 'thread-3')

    expect(lastDevboxThread('box-a')).toBe('thread-3')
    expect(lastDevboxThread('box-b')).toBe('thread-2')
    expect(lastDevboxThread('box-c')).toBeNull()
  })
})
