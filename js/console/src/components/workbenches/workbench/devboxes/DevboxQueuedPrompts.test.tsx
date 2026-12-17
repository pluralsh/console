import { MockedProvider } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { DevboxThreadFragment } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { isMcpOutcomePrompt } from './DevboxMcpApproval'
import { DevboxQueuedPrompts } from './DevboxQueuedPrompts'

const thread = (prompts: { promptId: string; text: string }[]) =>
  ({
    id: 't1',
    queuedPrompts: prompts.map((p) => ({
      ...p,
      attachments: [],
      queuedAt: '2026-12-17T19:00:00Z',
    })),
  }) as unknown as DevboxThreadFragment

const renderQueue = (t: DevboxThreadFragment) =>
  render(
    <MockedProvider mocks={[]}>
      <ThemeProvider theme={styledThemeDark}>
        <DevboxQueuedPrompts
          thread={t}
          running
        />
      </ThemeProvider>
    </MockedProvider>
  )

describe('DevboxQueuedPrompts', () => {
  it("leaves out an approval's outcome console delivered as a prompt", () => {
    renderQueue(
      thread([
        {
          promptId: 'mcp-approval:a1',
          text: 'Your exec_k8s_pod call was approved by someone and ran.',
        },
        { promptId: 'p1', text: 'and then fix the tests' },
      ])
    )
    expect(screen.getByText('1 Queued')).toBeTruthy()
    expect(screen.getByText('and then fix the tests')).toBeTruthy()
    expect(screen.queryByText(/exec_k8s_pod/)).toBeNull()
  })

  it('shows nothing when the only queued prompt is an outcome', () => {
    const { container } = renderQueue(
      thread([{ promptId: 'mcp-approval:a1', text: 'Your call was denied.' }])
    )
    expect(container.textContent).toBe('')
  })

  it('recognizes outcome prompts by their id', () => {
    expect(isMcpOutcomePrompt('mcp-approval:a1')).toBe(true)
    expect(isMcpOutcomePrompt('a1')).toBe(false)
    expect(isMcpOutcomePrompt(null)).toBe(false)
  })
})
