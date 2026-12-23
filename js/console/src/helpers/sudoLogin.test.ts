import { afterEach, describe, expect, it } from 'vitest'

import {
  getPendingSudoLogin,
  removePendingSudoLogin,
  savePendingSudoLogin,
  stateFromOidcUri,
  waitForSudoResult,
} from './sudoLogin'

describe('sudo login', () => {
  afterEach(() => localStorage.clear())

  it('reads the state of a login url', () => {
    expect(
      stateFromOidcUri(
        'https://idp.example.com/authorize?client_id=x&state=abc123&prompt=login'
      )
    ).toBe('abc123')
    expect(stateFromOidcUri('not a url')).toBeNull()
  })

  it('only recognizes states it saved', () => {
    savePendingSudoLogin('abc123', { mode: 'popup' })

    expect(getPendingSudoLogin('abc123')?.mode).toBe('popup')
    expect(getPendingSudoLogin('other')).toBeUndefined()
    expect(getPendingSudoLogin(null)).toBeUndefined()

    removePendingSudoLogin('abc123')
    expect(getPendingSudoLogin('abc123')).toBeUndefined()
  })

  it('accepts a result from its own origin and state only', async () => {
    const result = waitForSudoResult('abc123')
    const message = {
      type: 'plural-sudo',
      state: 'abc123',
      token: 'sudo-jwt',
      expiresAt: '2026-12-20T12:10:00Z',
    }

    window.dispatchEvent(
      new MessageEvent('message', {
        data: { ...message, token: 'evil' },
        origin: 'https://evil.example.com',
      })
    )
    window.dispatchEvent(
      new MessageEvent('message', {
        data: { ...message, state: 'other', token: 'other' },
        origin: window.location.origin,
      })
    )
    window.dispatchEvent(
      new MessageEvent('message', {
        data: message,
        origin: window.location.origin,
      })
    )

    await expect(result).resolves.toEqual({
      token: 'sudo-jwt',
      expiresAt: Date.parse('2026-12-20T12:10:00Z'),
    })
  })

  it('rejects when the login failed or is cancelled', async () => {
    const failed = waitForSudoResult('abc123')

    window.dispatchEvent(
      new MessageEvent('message', {
        data: { type: 'plural-sudo', state: 'abc123', error: 'wrong user' },
        origin: window.location.origin,
      })
    )
    await expect(failed).rejects.toThrow('wrong user')

    const controller = new AbortController()
    const cancelled = waitForSudoResult('def456', controller.signal)

    controller.abort()
    await expect(cancelled).rejects.toThrow('cancelled')
  })
})
