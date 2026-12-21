import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { SimpleToastProvider } from 'components/utils/SimpleToastContext'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it, vi } from 'vitest'

import type {
  DevboxInstanceFragment,
  DevboxPullRequestFragment,
  DevboxThreadFragment,
} from 'generated/graphql'
import {
  DevboxAgentType,
  DevboxThreadKind,
  DevboxThreadStage,
  DevboxThreadStatus,
  PrStatus,
} from 'generated/graphql'
import {
  DevboxImportableSessionsDocument,
  DevboxPullRequestsDocument,
  ImportDevboxThreadDocument,
} from 'generated/graphql-documents'

import {
  DevboxThreadList,
  ImportThreadModal,
  ThreadRow,
} from './DevboxThreadList'

it('keeps unavailable threads folded until requested and moves restored threads back', () => {
  const onSelect = vi.fn()
  const thread = {
    id: 'old',
    title: 'Snapshot chat',
    status: DevboxThreadStatus.Active,
    stage: DevboxThreadStage.Running,
    kind: DevboxThreadKind.Thread,
  }
  const mocks = [
    {
      request: {
        query: DevboxPullRequestsDocument,
        variables: { devboxInstanceId: 'box' },
      },
      result: { data: { pullRequests: null } },
    },
  ]
  const list = (missing: boolean) => (
    <MockedProvider mocks={mocks}>
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <SimpleToastProvider>
            <DevboxThreadList
              instance={
                {
                  id: 'box',
                  threads: [
                    {
                      ...thread,
                      error: missing ? { reason: 'SESSION_UNAVAILABLE' } : null,
                    },
                  ],
                } as DevboxInstanceFragment
              }
              selectedThreadId={null}
              onSelect={onSelect}
            />
          </SimpleToastProvider>
        </ThemeProvider>
      </MemoryRouter>
    </MockedProvider>
  )
  const view = render(list(true))
  expect(screen.queryByText('Snapshot chat')).toBeNull()
  fireEvent.click(screen.getByText('Unavailable'))
  fireEvent.click(screen.getByText('Snapshot chat'))
  expect(onSelect).toHaveBeenCalledWith('old')
  view.rerender(list(false))
  expect(screen.queryByText('Unavailable')).toBeNull()
  expect(screen.getByText('Running')).toBeTruthy()
  expect(screen.getByText('Snapshot chat')).toBeTruthy()
})

const pr = (n: number, status: PrStatus) =>
  ({
    id: `pr-${n}`,
    title: `PR ${n}`,
    url: `https://github.com/pluralsh/console/pull/${n}`,
    status,
  }) as DevboxPullRequestFragment

function renderRow(prs: DevboxPullRequestFragment[]) {
  const onSelect = vi.fn()
  render(
    // the PR list's title column links within the app
    <MemoryRouter>
      <ThemeProvider theme={styledThemeDark}>
        <ThreadRow
          thread={{ id: 't-1', title: 'Docker daemon' } as DevboxThreadFragment}
          state={'idle' as never}
          selected={false}
          unread={false}
          prs={prs}
          onSelect={onSelect}
        />
      </ThemeProvider>
    </MemoryRouter>
  )
  return onSelect
}

describe('ThreadRow', () => {
  afterEach(() => {
    vi.restoreAllMocks()
  })

  it('shows a single pull request as just its icon, opening it without selecting the thread', () => {
    const open = vi.spyOn(window, 'open').mockReturnValue(null)
    const onSelect = renderRow([pr(4762, PrStatus.Merged)])

    expect(screen.queryByText('#4762')).toBeNull()
    fireEvent.click(screen.getByLabelText('Pull request #4762'))
    expect(open).toHaveBeenCalledWith(
      'https://github.com/pluralsh/console/pull/4762',
      '_blank',
      'noopener,noreferrer'
    )
    expect(onSelect).not.toHaveBeenCalled()

    fireEvent.click(screen.getByText('Docker daemon'))
    expect(onSelect).toHaveBeenCalledOnce()
  })

  it('collapses several pull requests into one chip, whatever their state', () => {
    const onSelect = renderRow([
      pr(1, PrStatus.Open),
      pr(2, PrStatus.Merged),
      pr(3, PrStatus.Closed),
    ])
    expect(screen.getByText('3 PRs')).toBeTruthy()

    fireEvent.click(screen.getByText('3 PRs'))
    expect(onSelect).not.toHaveBeenCalled()
  })

  it('shows no chip for a thread without pull requests', () => {
    renderRow([])
    expect(screen.queryByText(/PR/)).toBeNull()
  })
})

describe('ImportThreadModal', () => {
  it('imports the listed native Antigravity conversation into the selected instance', async () => {
    const onImported = vi.fn()
    const onClose = vi.fn()
    const session = {
      agent: DevboxAgentType.Agy,
      sessionId: 'native',
      title: 'Native conversation',
      cwd: '/home/dev/checkout',
    }
    const instanceId = 'box'
    const mocks = [
      {
        request: {
          query: DevboxImportableSessionsDocument,
          variables: { instanceId },
        },
        result: {
          data: { devboxImportableSessions: [{ ...session, updatedAt: null }] },
        },
      },
      {
        request: {
          query: ImportDevboxThreadDocument,
          variables: { instanceId, attributes: session },
        },
        result: { data: { importDevboxThread: { id: 'imported' } } },
      },
    ]
    render(
      <MockedProvider mocks={mocks}>
        <ThemeProvider theme={styledThemeDark}>
          <ImportThreadModal
            instance={{ id: instanceId } as DevboxInstanceFragment}
            onImported={onImported}
            onClose={onClose}
          />
        </ThemeProvider>
      </MockedProvider>
    )
    expect(await screen.findByText('Native conversation')).toBeTruthy()
    expect(
      screen.getByText('Antigravity CLI · /home/dev/checkout')
    ).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Import' }))
    await waitFor(() => expect(onImported).toHaveBeenCalledWith('imported'))
    expect(onClose).toHaveBeenCalledOnce()
  })
})
