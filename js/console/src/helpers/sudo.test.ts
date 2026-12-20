import { ApolloError } from '@apollo/client'
import { GraphQLError } from 'graphql'
import { afterEach, describe, expect, it } from 'vitest'

import {
  clearSudoToken,
  getSudoToken,
  isSudoRequiredError,
  setSudoToken,
  SUDO_HEADER,
  SUDO_REQUIRED_MESSAGE,
  sudoHeaders,
} from './sudo'

describe('isSudoRequiredError', () => {
  it('spots the server asking for sudo mode', () => {
    expect(
      isSudoRequiredError(
        new ApolloError({
          graphQLErrors: [new GraphQLError(SUDO_REQUIRED_MESSAGE)],
        })
      )
    ).toBe(true)
    expect(isSudoRequiredError(new GraphQLError(SUDO_REQUIRED_MESSAGE))).toBe(
      true
    )
    // a mutation result's errors, eg with errorPolicy: 'all'
    expect(isSudoRequiredError([{ message: SUDO_REQUIRED_MESSAGE }])).toBe(true)
  })

  it('ignores every other error', () => {
    expect(isSudoRequiredError(undefined)).toBe(false)
    expect(isSudoRequiredError('sudo required')).toBe(false)
    expect(
      isSudoRequiredError(
        new ApolloError({
          graphQLErrors: [new GraphQLError('forbidden')],
        })
      )
    ).toBe(false)
    expect(isSudoRequiredError(new Error('sudo required'))).toBe(false)
  })
})

describe('sudo token', () => {
  afterEach(() => clearSudoToken())

  it('is only sent on sudo-gated operations', () => {
    setSudoToken({ token: 'sudo-jwt', expiresAt: Date.now() + 600_000 })

    expect(sudoHeaders('FetchTemporaryCredential')).toEqual({
      [SUDO_HEADER]: 'sudo-jwt',
    })
    expect(sudoHeaders('ApproveTemporaryCredentialRequest')).toEqual({
      [SUDO_HEADER]: 'sudo-jwt',
    })
    expect(sudoHeaders('Me')).toEqual({})
    expect(sudoHeaders(undefined)).toEqual({})
  })

  it('sends nothing without a token', () => {
    expect(sudoHeaders('FetchTemporaryCredential')).toEqual({})
  })

  it('drops an expired token, a little early', () => {
    const now = Date.parse('2026-12-20T12:00:00Z')

    setSudoToken({ token: 'sudo-jwt', expiresAt: '2026-12-20T12:00:10Z' })

    expect(getSudoToken(now)).toBeUndefined()
    expect(getSudoToken(now - 60_000)).toBeUndefined()
  })

  it('keeps an unexpired token', () => {
    const now = Date.parse('2026-12-20T12:00:00Z')

    setSudoToken({ token: 'sudo-jwt', expiresAt: '2026-12-20T12:10:00Z' })

    expect(getSudoToken(now)).toBe('sudo-jwt')
  })
})
