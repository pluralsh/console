import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it, vi } from 'vitest'

import type {
  DevboxPullRequestFragment,
  DevboxThreadFragment,
} from 'generated/graphql'
import {
  DevboxAgentType,
  DevboxInstanceStatus,
  DevboxThreadStage,
  PrStatus,
} from 'generated/graphql'

import { ThreadRow } from './DevboxThreadList'
import type { DevboxThreadState } from './devboxThreads'

const pr = (n: number, status: PrStatus) =>
  ({
    id: `pr-${n}`,
    title: `PR ${n}`,
    url: `https://github.com/pluralsh/console/pull/${n}`,
    status,
  }) as DevboxPullRequestFragment

function renderRow(
  prs: DevboxPullRequestFragment[],
  {
    stage,
    state = 'idle',
    instanceStatus = DevboxInstanceStatus.Running,
    nested,
  }: {
    stage?: DevboxThreadStage
    state?: DevboxThreadState
    instanceStatus?: DevboxInstanceStatus
    nested?: boolean
  } = {}
) {
  const onSelect = vi.fn()
  render(
    // the PR list's title column links within the app
    <MemoryRouter>
      <ThemeProvider theme={styledThemeDark}>
        <ThreadRow
          thread={
            {
              id: 't-1',
              title: 'Docker daemon',
              agent: DevboxAgentType.Claude,
              stage,
            } as DevboxThreadFragment
          }
          state={state}
          instanceStatus={instanceStatus}
          nested={nested}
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

  it('selects the session from anywhere on the row', () => {
    const onSelect = renderRow([pr(4762, PrStatus.Merged)])
    fireEvent.click(screen.getByText('Docker daemon'))
    expect(onSelect).toHaveBeenCalledOnce()
  })

  it('shows open over merged for a session with several pull requests', () => {
    renderRow([pr(1, PrStatus.Merged), pr(2, PrStatus.Open)])
    expect(screen.getByLabelText('Open pull request')).toBeTruthy()
  })

  it('opens a pull request from the menu without selecting the session', () => {
    const open = vi.spyOn(window, 'open').mockReturnValue(null)
    const onSelect = renderRow([pr(4762, PrStatus.Merged)])

    fireEvent.click(screen.getAllByRole('button')[1])
    fireEvent.click(screen.getByRole('option', { name: 'Open PR #4762' }))
    expect(open).toHaveBeenCalledWith(
      'https://github.com/pluralsh/console/pull/4762',
      '_blank',
      'noopener,noreferrer'
    )
    expect(onSelect).not.toHaveBeenCalled()
  })

  it('has no menu without actions or pull requests', () => {
    renderRow([])
    expect(screen.getAllByRole('button')).toHaveLength(1)
  })

  it.each([
    [DevboxThreadStage.NeedsReview, 'awaiting approval', 'Awaiting approval'],
    [DevboxThreadStage.NeedsReview, 'idle', 'Needs review'],
  ] as const)('says a %s session that is %s is "%s"', (stage, state, label) => {
    renderRow([], { stage, state })
    expect(screen.getByText(label)).toBeTruthy()
  })

  it('marks a running session in the gutter', () => {
    renderRow([], { stage: DevboxThreadStage.Running, state: 'running' })
    expect(screen.getByLabelText('Running')).toBeTruthy()
  })

  it('shows the agent ahead of the title and the progress after it', () => {
    renderRow([], { stage: DevboxThreadStage.Completed })
    const agent = screen.getByLabelText('Claude Code')
    const title = screen.getByText('Docker daemon')
    const progress = screen.getByLabelText('Completed')
    const { DOCUMENT_POSITION_FOLLOWING: after } = Node
    expect(agent.compareDocumentPosition(title) & after).toBeTruthy()
    expect(title.compareDocumentPosition(progress) & after).toBeTruthy()
    expect(screen.queryByText('Claude Code')).toBeNull()
  })

  it('leaves the agent to the parent on a subagent', () => {
    renderRow([], { nested: true })
    expect(screen.queryByText('Docker daemon')).not.toBeNull()
    expect(screen.queryByLabelText('Claude Code')).toBeNull()
  })

  it('has no text about the state of a completed session', () => {
    renderRow([], { stage: DevboxThreadStage.Completed })
    expect(screen.queryByLabelText('Running')).toBeNull()
    expect(screen.queryByText(/completed|done|running|review/i)).toBeNull()
  })

  it('pauses a running session while its instance is suspended', () => {
    renderRow([], {
      stage: DevboxThreadStage.Running,
      state: 'running',
      instanceStatus: DevboxInstanceStatus.Suspended,
    })
    expect(screen.getByText('Paused')).toBeTruthy()
    expect(screen.queryByLabelText('Running')).toBeNull()
  })

  it.each([
    [DevboxThreadStage.Running, 'running'],
    [DevboxThreadStage.NeedsReview, 'awaiting approval'],
  ] as const)(
    'drops a %s state once the instance has ended',
    (stage, state) => {
      renderRow([], {
        stage,
        state,
        instanceStatus: DevboxInstanceStatus.Failed,
      })
      expect(screen.queryByLabelText('Running')).toBeNull()
      expect(screen.queryByText(/running|paused|approval|review/i)).toBeNull()
    }
  )
})
