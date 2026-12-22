import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { DevboxThreadStatus } from 'generated/graphql'
import { DismissDevboxThreadDocument } from 'generated/graphql-documents'
import { ThemeProvider } from 'styled-components'
import { expect, it, vi } from 'vitest'

import { DevboxComposer, persistComposerDraft } from './DevboxComposer'
import { MissingSession } from './DevboxThreadPane'
import {
  PendingPromptContext,
  withPendingPrompts,
} from './devboxPendingPrompts'
import { DevboxTranscript } from './DevboxTranscript'

const pending = {
  threadId: 'old',
  promptId: 'p1',
  text: 'failed text',
  files: [new File(['data'], 'notes.md')],
  state: 'failed' as const,
}

it('waits for confirmation before offering to recover or dismiss a session', () => {
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MissingSession
        checking
        instanceId="box"
        threadId="checking"
        pending={[]}
        queue={[]}
        openNew={vi.fn()}
      />
    </ThemeProvider>
  )
  expect(screen.getByText('Checking session recovery')).toBeTruthy()
  expect(screen.queryByText(/restored snapshot/)).toBeNull()
  expect(screen.queryByRole('button')).toBeNull()
})

it('copies unsent text into an editable new draft only on request', () => {
  const openNew = vi.fn()
  const send = vi.fn()
  persistComposerDraft('old', { text: 'still typing', files: [] })
  persistComposerDraft('new:box', { text: 'previous draft', files: [] })
  const notice = render(
    <ThemeProvider theme={styledThemeDark}>
      <MissingSession
        instanceId="box"
        threadId="old"
        pending={[
          pending,
          {
            ...pending,
            promptId: 'sent',
            state: 'sent',
            text: 'already delivered',
          },
          {
            ...pending,
            promptId: 'file',
            state: 'sent',
            text: '',
            files: [new File(['data'], 'queued.md')],
          },
          {
            ...pending,
            promptId: 'mcp-approval:local',
            text: 'local result',
            files: [new File(['result'], 'internal.txt')],
          },
        ]}
        queue={[
          { prompt_id: 'file', text: null, attachments: ['queued.md'] },
          { prompt_id: 'p1', text: 'duplicate' },
          { prompt_id: 'mcp-approval:server', text: 'queued result' },
          { prompt_id: 'p2', text: 'queued text', attachments: ['old.txt'] },
        ]}
        openNew={openNew}
      />
    </ThemeProvider>
  )
  expect(screen.getByText(/restored snapshot/)).toBeTruthy()
  expect(screen.getByText(/Reattach files/)).toBeTruthy()
  expect(screen.queryByLabelText('Prompt')).toBeNull()
  expect(openNew).not.toHaveBeenCalled()
  fireEvent.click(screen.getByRole('button', { name: /Start a new session/ }))
  expect(openNew).toHaveBeenCalledOnce()
  fireEvent.click(screen.getByRole('button', { name: /Start a new session/ }))
  notice.unmount()
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxComposer
        draftKey="new:box"
        commands={[]}
        onSubmit={send}
      />
    </ThemeProvider>
  )
  const text = screen.getByLabelText('Prompt').textContent
  for (const part of [
    'previous draft',
    'queued text',
    'failed text',
    'still typing',
  ])
    expect(text?.split(part)).toHaveLength(2)
  expect(text).not.toContain('duplicate')
  expect(text).not.toContain('already delivered')
  expect(text).not.toContain('queued result')
  expect(text).not.toContain('local result')
  expect(screen.getAllByText('notes.md')).toHaveLength(1)
  expect(screen.getAllByText('queued.md')).toHaveLength(1)
  expect(screen.queryByText('internal.txt')).toBeNull()
  expect(send).not.toHaveBeenCalled()
})

it('copies the draft and navigates only on successful dismissal', async () => {
  persistComposerDraft('new:restored', { text: 'existing', files: [] })
  const openNew = vi.fn()
  const request = {
    query: DismissDevboxThreadDocument,
    variables: { id: 'lost' },
  }
  const result = {
    data: {
      dismissDevboxThread: {
        id: 'lost',
        status: DevboxThreadStatus.Deleted,
      },
    },
  }
  const notice = render(
    <MockedProvider
      mocks={[
        { request, error: new Error('Already restored') },
        { request, result },
      ]}
    >
      <ThemeProvider theme={styledThemeDark}>
        <MissingSession
          instanceId="restored"
          threadId="lost"
          pending={[pending]}
          queue={[{ prompt_id: 'p2', text: 'keep queued' }]}
          openNew={openNew}
        />
      </ThemeProvider>
    </MockedProvider>
  )
  fireEvent.click(screen.getByRole('button', { name: 'Dismiss session' }))
  expect(screen.getByText(/hides the session for everyone/)).toBeTruthy()
  expect(openNew).not.toHaveBeenCalled()
  const confirm = () =>
    fireEvent.click(
      screen.getByRole('button', { name: 'Dismiss and copy draft' })
    )
  confirm()
  expect(await screen.findByText(/Already restored/)).toBeTruthy()
  expect(openNew).not.toHaveBeenCalled()
  const renderDraft = () =>
    render(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxComposer
          draftKey="new:restored"
          commands={[]}
          onSubmit={vi.fn()}
        />
      </ThemeProvider>
    )
  const draft = renderDraft()
  expect(screen.getByLabelText('Prompt').textContent).toBe('existing')
  draft.unmount()
  confirm()
  await waitFor(() => expect(openNew).toHaveBeenCalledOnce())
  notice.unmount()
  renderDraft()
  expect(
    screen.getByLabelText('Prompt').textContent?.split('keep queued')
  ).toHaveLength(2)
  expect(screen.getByText('notes.md')).toBeTruthy()
  expect(screen.getByLabelText('Prompt').textContent).toContain('existing')
})

it('keeps recovery available in a tab where another viewer dismissed the session', () => {
  const openNew = vi.fn()
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MissingSession
        dismissed
        instanceId="other"
        threadId="other-old"
        pending={[]}
        queue={[]}
        openNew={openNew}
      />
    </ThemeProvider>
  )
  expect(screen.queryByRole('button', { name: 'Dismiss session' })).toBeNull()
  fireEvent.click(screen.getByRole('button', { name: /Start a new session/ }))
  expect(openNew).toHaveBeenCalledOnce()
})

it('ignores attachments from internal outcomes when suggesting reattachment', () => {
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MissingSession
        instanceId="box"
        threadId="old"
        pending={[]}
        queue={[
          {
            prompt_id: 'mcp-approval:only',
            text: 'internal result',
            attachments: ['internal.txt'],
          },
        ]}
        openNew={vi.fn()}
      />
    </ThemeProvider>
  )
  expect(screen.queryByText(/Reattach files/)).toBeNull()
})

it('disables Retry on an already failed message', () => {
  const retry = vi.fn()
  const entities = withPendingPrompts({ id: 'old' }, [], [pending])
  render(
    <ThemeProvider theme={styledThemeDark}>
      <PendingPromptContext
        value={{
          get: () => pending,
          retry,
          dismiss: vi.fn(),
          unavailable: true,
        }}
      >
        <DevboxTranscript entities={entities} />
      </PendingPromptContext>
    </ThemeProvider>
  )
  const button = screen.getByRole('button', { name: 'Retry' })
  fireEvent.click(button)
  expect(button.hasAttribute('disabled')).toBe(true)
  expect(retry).not.toHaveBeenCalled()
})
