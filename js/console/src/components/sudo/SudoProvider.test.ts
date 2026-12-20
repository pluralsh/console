import { ApolloError } from '@apollo/client'
import { GraphQLError } from 'graphql'
import { SUDO_REQUIRED_MESSAGE } from 'helpers/sudo'
import { describe, expect, it, vi } from 'vitest'

import { runWithSudo } from './SudoProvider'

const sudoError = () =>
  new ApolloError({ graphQLErrors: [new GraphQLError(SUDO_REQUIRED_MESSAGE)] })

describe('runWithSudo', () => {
  it("doesn't ask for sudo mode when the server doesn't", async () => {
    const requestSudo = vi.fn()

    await expect(runWithSudo(async () => 'ok', requestSudo)).resolves.toBe('ok')
    expect(requestSudo).not.toHaveBeenCalled()
  })

  it('logs in again and retries once on the sudo error', async () => {
    const fn = vi
      .fn()
      .mockRejectedValueOnce(sudoError())
      .mockResolvedValueOnce('ok')
    const requestSudo = vi.fn().mockResolvedValue(undefined)

    await expect(runWithSudo(fn, requestSudo)).resolves.toBe('ok')
    expect(requestSudo).toHaveBeenCalledOnce()
    expect(fn).toHaveBeenCalledTimes(2)
  })

  it('handles the sudo error in a resolved result too', async () => {
    const fn = vi
      .fn()
      .mockResolvedValueOnce({ errors: [{ message: SUDO_REQUIRED_MESSAGE }] })
      .mockResolvedValueOnce({ data: 1 })

    await expect(runWithSudo(fn, async () => {})).resolves.toEqual({ data: 1 })
  })

  it('gives up after one retry', async () => {
    const fn = vi.fn().mockRejectedValue(sudoError())

    await expect(runWithSudo(fn, async () => {})).rejects.toThrow(
      "didn't accept your new login"
    )
    expect(fn).toHaveBeenCalledTimes(2)
  })

  it('passes other errors through without asking', async () => {
    const requestSudo = vi.fn()

    await expect(
      runWithSudo(() => Promise.reject(new Error('boom')), requestSudo)
    ).rejects.toThrow('boom')
    expect(requestSudo).not.toHaveBeenCalled()
  })

  it('stops when the login is cancelled', async () => {
    const fn = vi.fn().mockRejectedValue(sudoError())

    await expect(
      runWithSudo(fn, () => Promise.reject(new Error('cancelled')))
    ).rejects.toThrow('cancelled')
    expect(fn).toHaveBeenCalledOnce()
  })
})
