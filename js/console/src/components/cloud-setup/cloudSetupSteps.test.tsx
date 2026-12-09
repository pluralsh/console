import { MockedProvider, MockedResponse } from '@apollo/client/testing'
import { act, renderHook, waitFor } from '@testing-library/react'
import { ScmType } from 'generated/graphql'
import { ScmConnectionDocument } from 'generated/graphql-documents'
import { ReactNode } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { beforeEach, describe, expect, it, vi } from 'vitest'

import { SetupStepKey, useCloudSetupSteps } from './cloudSetupSteps'

vi.mock('components/contexts', () => ({
  useLogin: () => ({ configuration: { cloud: true, installed: true } }),
}))

const connection = {
  __typename: 'ScmConnection',
  id: 'scm-1',
  name: 'plural',
  insertedAt: null,
  updatedAt: null,
  type: ScmType.Github,
  username: null,
  baseUrl: null,
  apiUrl: null,
  azure: null,
}

const scmQuery = (scmConnection: typeof connection | null): MockedResponse => ({
  request: { query: ScmConnectionDocument, variables: { name: 'plural' } },
  result: { data: { scmConnection } },
  maxUsageCount: 10,
})

const wrapper =
  (mocks: MockedResponse[]) =>
  ({ children }: { children: ReactNode }) => (
    <MockedProvider mocks={mocks}>
      <MemoryRouter>{children}</MemoryRouter>
    </MockedProvider>
  )

const webhookStep = (steps: { key: SetupStepKey; done: boolean }[]) =>
  steps.find((s) => s.key === SetupStepKey.Webhook)

describe('useCloudSetupSteps', () => {
  beforeEach(() => localStorage.clear())

  it("doesn't ask for a webhook for a connection made outside the card", async () => {
    const { result } = renderHook(() => useCloudSetupSteps(), {
      wrapper: wrapper([scmQuery(connection)]),
    })

    await waitFor(() => expect(result.current.scmConnected).toBe(true))
    expect(result.current.webhookDone).toBe(true)
    expect(webhookStep(result.current.steps)?.done).toBe(true)
  })

  it('moves on to the webhook after connecting', async () => {
    const { result } = renderHook(() => useCloudSetupSteps(), {
      wrapper: wrapper([scmQuery(null)]),
    })

    await waitFor(() => expect(result.current.scmConnected).toBe(false))
    act(() => result.current.onScmCreated())

    expect(result.current.activeStep).toBe(SetupStepKey.Webhook)
    expect(result.current.webhookDone).toBe(false)
  })

  it('keeps the webhook outstanding over a connection the card made, until it is handled', async () => {
    localStorage.setItem('plural-cloud-setup-webhook-pending', 'true')
    const { result } = renderHook(() => useCloudSetupSteps(), {
      wrapper: wrapper([scmQuery(connection)]),
    })

    await waitFor(() => expect(result.current.scmConnected).toBe(true))
    expect(result.current.webhookDone).toBe(false)
    expect(webhookStep(result.current.steps)?.done).toBe(false)

    act(() => result.current.onWebhookDone())
    expect(result.current.webhookDone).toBe(true)
  })

  it('ends a pending webhook step when the card is dismissed', async () => {
    localStorage.setItem('plural-cloud-setup-webhook-pending', 'true')
    const { result } = renderHook(() => useCloudSetupSteps(), {
      wrapper: wrapper([scmQuery(connection)]),
    })
    await waitFor(() => expect(result.current.scmConnected).toBe(true))
    expect(result.current.webhookDone).toBe(false)

    act(() => result.current.dismiss())

    expect(result.current.dismissed).toBe(true)
    expect(localStorage.getItem('plural-cloud-setup-webhook-pending')).toBe(
      'false'
    )
  })
})
