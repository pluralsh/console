import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

import {
  clearAllTemporaryClusterCredentials,
  clearTemporaryClusterCredential,
  getTemporaryClusterCredentialsSnapshot,
  kasAuthorization,
  onTemporaryClusterCredentialChange,
  setTemporaryClusterCredential,
} from './temporaryCredentialStore'

const userToken = () => 'user-jwt'
const credential = (overrides = {}) => ({
  clusterId: 'cluster-1',
  clusterName: 'prod',
  token: 'jit-jwt',
  expiresAt: Date.now() + 30 * 60_000,
  requestId: 'request-1',
  groupName: 'plrl:jit:admins',
  ...overrides,
})

describe('temporary cluster credentials', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => {
    clearAllTemporaryClusterCredentials()
    vi.useRealTimers()
  })

  it("uses the user's own token by default", () => {
    expect(kasAuthorization('cluster-1', userToken)).toBe(
      'Bearer plrl:cluster-1:user-jwt'
    )
  })

  it('uses the temporary token for its cluster only', () => {
    setTemporaryClusterCredential(credential())

    expect(kasAuthorization('cluster-1', userToken)).toBe(
      'Bearer plrl:cluster-1:jit-jwt'
    )
    expect(kasAuthorization('cluster-2', userToken)).toBe(
      'Bearer plrl:cluster-2:user-jwt'
    )
  })

  it('falls back once it is stopped', () => {
    setTemporaryClusterCredential(credential())
    clearTemporaryClusterCredential('cluster-1')

    expect(kasAuthorization('cluster-1', userToken)).toBe(
      'Bearer plrl:cluster-1:user-jwt'
    )
    expect(getTemporaryClusterCredentialsSnapshot()).toEqual([])
  })

  it('clears itself when it expires', () => {
    const listener = vi.fn()
    const unsubscribe = onTemporaryClusterCredentialChange(listener)

    setTemporaryClusterCredential(credential({ expiresAt: Date.now() + 1000 }))
    expect(listener).toHaveBeenCalledWith('cluster-1')
    expect(getTemporaryClusterCredentialsSnapshot()).toHaveLength(1)

    vi.advanceTimersByTime(1001)

    expect(listener).toHaveBeenCalledTimes(2)
    expect(getTemporaryClusterCredentialsSnapshot()).toEqual([])
    expect(kasAuthorization('cluster-1', userToken)).toBe(
      'Bearer plrl:cluster-1:user-jwt'
    )
    unsubscribe()
  })

  it('never uses an expired token, even before its timer fires', () => {
    setTemporaryClusterCredential(credential())

    expect(
      kasAuthorization('cluster-1', userToken, Date.now() + 31 * 60_000)
    ).toBe('Bearer plrl:cluster-1:user-jwt')
  })

  it('ignores an already expired credential', () => {
    setTemporaryClusterCredential(credential({ expiresAt: Date.now() - 1 }))

    expect(getTemporaryClusterCredentialsSnapshot()).toEqual([])
  })
})
