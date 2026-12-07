import { MockedProvider, MockedResponse } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { ScmType } from 'generated/graphql'
import {
  CreateScmConnectionDocument,
  ScmConnectionDocument,
} from 'generated/graphql-documents'
import { Suspense } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { GitHubSetupStep } from './GitHubSetupStep'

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
})

describe('GitHubSetupStep', () => {
  it('creates the canonical GitHub connection from a token, then asks for a webhook', async () => {
    const created = vi.fn(() => ({
      data: { createScmConnection: connection },
    }))
    const mocks: MockedResponse[] = [
      scmQuery(null),
      {
        request: {
          query: CreateScmConnectionDocument,
          variables: {
            attributes: {
              name: 'plural',
              type: ScmType.Github,
              token: 'ghp_token',
            },
          },
        },
        result: created,
      },
      // refetched after the create, and again as the step re-renders
      scmQuery(connection),
      scmQuery(connection),
    ]

    // the step suspends on its first query, which React only lets settle in an awaited act
    await act(async () => {
      render(
        <MockedProvider mocks={mocks}>
          <MemoryRouter>
            <ThemeProvider theme={styledThemeDark}>
              <Suspense fallback="loading">
                <GitHubSetupStep />
              </Suspense>
            </ThemeProvider>
          </MemoryRouter>
        </MockedProvider>
      )
    })

    // no GitHub app path: just the token form, locked to GitHub
    expect(await screen.findByText(/personal access token/)).toBeTruthy()
    expect(screen.queryByText('Install on GitHub')).toBeNull()
    expect(screen.queryByText('Use GitHub App Auth')).toBeNull()

    const create = screen.getByRole('button', { name: 'Create SCM Connection' })
    expect(create.hasAttribute('disabled')).toBe(true)

    fireEvent.change(screen.getByPlaceholderText('Enter access token'), {
      target: { value: 'ghp_token' },
    })
    fireEvent.click(create)

    await waitFor(() => expect(created).toHaveBeenCalled())
    expect(await screen.findByText(/create a webhook/)).toBeTruthy()
  })
})
