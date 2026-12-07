import { MockedProvider, MockedResponse } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { GraphQLError } from 'graphql'
import { ScmType } from 'generated/graphql'
import {
  CreateScmWebhookDocument,
  CreateScmWebhookPointerDocument,
  ScmConnectionDocument,
} from 'generated/graphql-documents'
import { Suspense } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { WebhookSetupStep } from './WebhookSetupStep'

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

const hook = {
  __typename: 'ScmWebhook',
  id: 'hook-1',
  name: 'plrl-hook-1',
  owner: 'acme',
  type: ScmType.Github,
  url: 'https://console.example.com/ext/v1/webhooks/github/abc',
  insertedAt: null,
  updatedAt: null,
}

const scmQuery: MockedResponse = {
  request: { query: ScmConnectionDocument, variables: { name: 'plural' } },
  result: { data: { scmConnection: connection } },
  maxUsageCount: 10,
}

async function renderStep(mocks: MockedResponse[], onDone = vi.fn()) {
  // the step suspends on its query, which React only lets settle in an awaited act
  await act(async () => {
    render(
      <MockedProvider mocks={mocks}>
        <MemoryRouter>
          <ThemeProvider theme={styledThemeDark}>
            <Suspense fallback="loading">
              <WebhookSetupStep
                onDone={onDone}
                onConnectScm={vi.fn()}
              />
            </Suspense>
          </ThemeProvider>
        </MemoryRouter>
      </MockedProvider>
    )
  })

  return onDone
}

async function submitOrganization() {
  fireEvent.change(await screen.findByPlaceholderText('Enter organization'), {
    target: { value: 'acme' },
  })
  fireEvent.click(screen.getByRole('button', { name: 'Create webhook' }))
}

describe('WebhookSetupStep', () => {
  it('creates the webhook with the connection first', async () => {
    const created = vi.fn(() => ({ data: { createScmWebhook: hook } }))
    const onDone = await renderStep([
      scmQuery,
      {
        request: {
          query: CreateScmWebhookDocument,
          variables: { connectionId: 'scm-1', owner: 'acme' },
        },
        result: created,
      },
    ])

    await submitOrganization()

    await waitFor(() => expect(onDone).toHaveBeenCalled())
    expect(created).toHaveBeenCalled()
  })

  it('falls back to a webhook added by hand when the connection cannot create one', async () => {
    const pointer = vi.fn(() => ({ data: { createScmWebhookPointer: hook } }))
    const onDone = await renderStep([
      scmQuery,
      {
        request: {
          query: CreateScmWebhookDocument,
          variables: { connectionId: 'scm-1', owner: 'acme' },
        },
        result: {
          errors: [new GraphQLError('failed to create webhook: Not Found')],
        },
      },
      {
        request: { query: CreateScmWebhookPointerDocument },
        variableMatcher: ({ attributes }) =>
          attributes.type === ScmType.Github &&
          attributes.owner === 'acme' &&
          attributes.hmac === 'my-secret',
        result: pointer,
      },
    ])

    await submitOrganization()

    // the failure shows above the manual form, which keeps the organization
    expect(await screen.findByText(/failed to create webhook/)).toBeTruthy()
    expect(onDone).not.toHaveBeenCalled()
    expect(screen.getByDisplayValue('acme')).toBeTruthy()

    // a secret edited with stray spaces is saved, and shown, trimmed
    fireEvent.change(screen.getByDisplayValue(/^[A-Za-z0-9]{32}$/), {
      target: { value: '  my-secret  ' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }))

    expect(await screen.findByText(hook.url)).toBeTruthy()
    // getByText normalizes whitespace, so compare the raw text
    expect(
      screen.getAllByText('my-secret', { normalizer: (text) => text })
    ).toHaveLength(1)
    expect(pointer).toHaveBeenCalled()
    fireEvent.click(
      screen.getByRole('button', { name: "I've added the webhook" })
    )
    expect(onDone).toHaveBeenCalled()
  })
})
