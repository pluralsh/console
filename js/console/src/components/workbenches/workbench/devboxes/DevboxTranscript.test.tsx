import { styledThemeDark } from '@pluralsh/design-system'
import { act, fireEvent, render, screen } from '@testing-library/react'
import {
  DevboxContentBlockType,
  DevboxEntityFragment,
  DevboxEntityType,
  DevboxToolCallContentType,
  WorkbenchToolType,
} from 'generated/graphql'
import { ReactNode } from 'react'
import { ThemeProvider } from 'styled-components'
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'

import { DevboxFileOpenContext } from 'components/ai/chatbot/DevboxFileChip'
import {
  ContentBlockView,
  DevboxTranscript,
  thoughtDuration,
  TranscriptPlacement,
  unfence,
} from './DevboxTranscript'
import { McpToolIndexContext, mcpToolIndex } from './devboxIntegrations'
import { acpContentBlock, acpToolCallContent } from './devboxTimeline'

vi.mock('components/ai/chatbot/ChatMarkdown', async (importOriginal) => ({
  ...(await importOriginal<object>()),
  ChatMarkdown: ({ text }: { text: string }) => <p>{text}</p>,
}))

beforeAll(() => {
  vi.stubGlobal(
    'ResizeObserver',
    class {
      observe() {}
      unobserve() {}
      disconnect() {}
    }
  )
})
afterAll(() => vi.unstubAllGlobals())

const renderTranscript = (node: ReactNode) =>
  render(<ThemeProvider theme={styledThemeDark}>{node}</ThemeProvider>)

// a file edit's diff is computed asynchronously once it mounts
const settleDiffs = () => act(async () => {})

const entity = (
  e: Partial<DevboxEntityFragment> & Pick<DevboxEntityFragment, 'type'>
): DevboxEntityFragment => ({
  id: `${e.type}-${e.position ?? 0}`,
  sessionId: 's',
  settled: true,
  ...e,
})

const text = (t: string) => ({
  __typename: 'DevboxTextContent' as const,
  type: DevboxContentBlockType.Text,
  text: t,
})

const kindsOf = (container: HTMLElement) =>
  [...container.querySelectorAll('[data-entity]')].map((n) =>
    n.getAttribute('data-entity')
  )

describe('unfence', () => {
  it('strips a fence wrapping the whole output', () => {
    expect(unfence('```console\nhello\nworld\n```')).toBe('hello\nworld')
    expect(unfence('```\nhello\n```\n')).toBe('hello')
  })

  it('leaves partially fenced or unfenced text alone', () => {
    expect(unfence('hello')).toBe('hello')
    const mixed = 'ran:\n```console\nhello\n```'
    expect(unfence(mixed)).toBe(mixed)
  })
})

describe('DevboxTranscript', () => {
  it('marks the newest thought as thinking only while the turn runs', () => {
    const thought = (position: number) =>
      entity({
        type: DevboxEntityType.AgentThought,
        position,
        message: { content: [text(`thought ${position}`)] },
      })
    const thinking = (container: HTMLElement) =>
      [...container.querySelectorAll('[data-entity="agent-thought"]')].map(
        (n) => n.hasAttribute('data-streaming')
      )

    const { container, rerender } = renderTranscript(
      <DevboxTranscript
        running
        entities={[thought(1), thought(2)]}
      />
    )
    expect(thinking(container)).toEqual([false, true])

    rerender(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxTranscript entities={[thought(1), thought(2)]} />
      </ThemeProvider>
    )
    expect(thinking(container)).toEqual([false, false])

    rerender(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxTranscript
          running
          entities={[
            thought(1),
            entity({
              type: DevboxEntityType.AgentMessage,
              position: 2,
              message: { content: [text('done')] },
            }),
          ]}
        />
      </ThemeProvider>
    )
    expect(thinking(container)).toEqual([false])
  })

  it('says how long a finished thought took', () => {
    const at = (s: number) =>
      new Date(Date.UTC(2026, 0, 1, 0, 0, s)).toISOString()
    const { container } = renderTranscript(
      <DevboxTranscript
        running
        entities={[
          entity({
            type: DevboxEntityType.AgentThought,
            position: 1,
            createdAt: at(0),
            updatedAt: at(4),
            message: { content: [text('long')] },
          }),
          entity({
            type: DevboxEntityType.AgentThought,
            position: 2,
            createdAt: at(10),
            updatedAt: at(11),
            message: { content: [text('short')] },
          }),
          entity({
            type: DevboxEntityType.AgentThought,
            position: 3,
            createdAt: at(20),
            updatedAt: at(30),
            message: { content: [text('ongoing')] },
          }),
        ]}
      />
    )
    expect(
      [...container.querySelectorAll('[data-entity="agent-thought"]')].map(
        (n) => n.textContent?.replace(/long|short|ongoing/, '').trim()
      )
    ).toEqual(['Thought 4s', 'Thought briefly', 'Thinking'])
  })

  it('formats thought durations', () => {
    const took = (ms: number) =>
      thoughtDuration({
        createdAt: '2026-01-01T00:00:00.000Z',
        updatedAt: new Date(
          Date.parse('2026-01-01T00:00:00.000Z') + ms
        ).toISOString(),
      })
    expect(took(1999)).toBe('briefly')
    expect(took(2000)).toBe('2s')
    expect(took(59_400)).toBe('59s')
    expect(took(65_000)).toBe('1m 5s')
    expect(took(120_000)).toBe('2m')
    expect(thoughtDuration({ createdAt: null, updatedAt: null })).toBeNull()
  })

  it('renders each known entity kind', async () => {
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.UserMessage,
            position: 1,
            message: { content: [text('fix the build')] },
          }),
          entity({
            type: DevboxEntityType.AgentMessage,
            position: 2,
            message: { content: [text('On it')] },
          }),
          entity({
            type: DevboxEntityType.ToolCall,
            position: 3,
            toolCall: {
              toolCallId: 'tc',
              title: 'Edit main.ts',
              kind: 'edit',
              status: 'completed',
              locations: [{ path: 'src/main.ts', line: 4 }],
              content: [
                {
                  __typename: 'DevboxToolCallDiff',
                  type: DevboxToolCallContentType.Diff,
                  path: 'src/main.ts',
                  oldText: 'a',
                  newText: 'b',
                },
                {
                  __typename: 'DevboxToolCallTerminal',
                  type: DevboxToolCallContentType.Terminal,
                  terminalId: 'term-1',
                },
              ],
            },
          }),
          entity({
            type: DevboxEntityType.Terminal,
            position: 4,
            terminal: { terminalId: 'term-1', output: 'hidden' },
          }),
          entity({
            type: DevboxEntityType.Plan,
            position: 5,
            plan: {
              entries: [
                { content: 'Find bug', status: 'completed' },
                { content: 'Fix bug', status: 'pending', priority: 'high' },
              ],
            },
          }),
          entity({
            type: DevboxEntityType.Terminal,
            position: 6,
            terminal: {
              terminalId: 'term-2',
              command: 'yarn',
              args: ['build'],
              output: 'built',
              exitCode: 0,
            },
          }),
        ]}
        terminal={(id) =>
          id === 'term-1' ? { terminalId: id, output: 'ok', exitCode: 0 } : null
        }
      />
    )
    await settleDiffs()
    expect(kindsOf(container)).toEqual([
      'user-message',
      'agent-message',
      'tool-call',
      'plan',
      'terminal',
    ])
    expect(screen.getByText('fix the build')).toBeTruthy()
    expect(screen.getByText('On it')).toBeTruthy()
    const diff = container.querySelector('[data-content="diff"]')
    expect(diff?.textContent).toContain('src/main.ts')
    expect(diff?.textContent).toContain('+1')
    expect(screen.queryByText('hidden')).toBeNull()
    expect(screen.getByText('Plan · 1/2')).toBeTruthy()
    expect(screen.getByText('Fix bug')).toBeTruthy()
    expect(container.textContent).toContain('yarn build')
  })

  it('shows an answered question as what was asked and chosen, outside tool groups', () => {
    const read = (position: number) =>
      entity({
        type: DevboxEntityType.ToolCall,
        position,
        toolCall: {
          toolCallId: `tc-${position}`,
          kind: 'read',
          status: 'completed',
          rawInput: { file_path: `${position}.ts` },
          content: [],
        },
      })
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          read(1),
          entity({
            type: DevboxEntityType.ToolCall,
            position: 2,
            toolCall: {
              toolCallId: 'ask',
              kind: 'other',
              title: 'Asking for your input',
              status: 'completed',
              rawInput: {
                questions: [
                  {
                    question: 'Which default?',
                    header: 'Default',
                    options: [{ label: 'Restrict' }, { label: 'Allow' }],
                    multiSelect: false,
                  },
                ],
              },
              content: [
                acpToolCallContent({
                  type: 'content',
                  content: {
                    type: 'text',
                    text: 'The user answered: "Which default?"="Restrict" notes: for now. Read the answers carefully — and follow what they actually say.',
                  },
                }),
              ],
            },
          }),
          read(3),
        ]}
      />
    )
    const asked = container.querySelector('[data-entity="questions"]')!
    expect(asked.textContent).toContain('Which default?')
    expect(asked.querySelector('[data-answer="option"]')?.textContent).toBe(
      'Restrict'
    )
    expect(asked.textContent).toContain('for now')
    expect(asked.textContent).not.toContain('Read the answers carefully')
    expect(container.textContent).not.toContain('Asking for your input')
  })

  it('shows a compaction call as a plain note, not a tool, outside tool groups', () => {
    const read = (position: number) =>
      entity({
        type: DevboxEntityType.ToolCall,
        position,
        toolCall: {
          toolCallId: `tc-${position}`,
          kind: 'read',
          status: 'completed',
          rawInput: { file_path: `${position}.ts` },
          content: [],
        },
      })
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          read(1),
          entity({
            type: DevboxEntityType.ToolCall,
            position: 2,
            toolCall: {
              toolCallId: 'compact',
              kind: 'other',
              title: 'Compact conversation',
              status: 'completed',
              meta: { jetbrains: { air: { contextCompaction: {} } } },
              content: [],
            },
          }),
          read(3),
        ]}
      />
    )
    const note = container.querySelector('[data-entity="compaction-call"]')!
    expect(note.textContent).toBe('Compact conversation')
    expect(note.querySelector('svg, button')).toBeNull()
    expect(note.closest('button')).toBeNull()
    expect(
      container.querySelectorAll('[data-entity="compaction-call"]')
    ).toHaveLength(1)
  })

  it('groups consecutive tool calls and keeps commands standalone', async () => {
    const tool = (
      position: number,
      kind: string,
      rawInput: Record<string, unknown>
    ) =>
      entity({
        type: DevboxEntityType.ToolCall,
        position,
        toolCall: {
          toolCallId: `tc-${position}`,
          kind,
          status: 'completed',
          rawInput,
          content: [],
        },
      })
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          tool(1, 'read', { file_path: 'a.ts' }),
          tool(2, 'read', { file_path: 'b.ts' }),
          tool(3, 'search', { pattern: 'foo' }),
          tool(4, 'execute', { command: 'ls -la' }),
          tool(5, 'read', { file_path: 'c.ts' }),
          tool(6, 'edit', {
            file_path: 'c.ts',
            old_string: 'foo',
            new_string: 'bar',
          }),
          tool(7, 'read', { file_path: 'd.ts' }),
        ]}
      />
    )
    await settleDiffs()
    expect(screen.getByText('2 reads, 1 grep')).toBeTruthy()
    expect(screen.queryByText('a.ts')).toBeNull()
    expect(container.textContent).toContain('ls -la')
    expect(
      container.querySelector('[data-content="diff"]')?.textContent
    ).toContain('c.ts')
  })

  it('answers an approval under its tool call, outside any tool group', () => {
    const read = (toolCallId: string, position: number) =>
      entity({
        type: DevboxEntityType.ToolCall,
        position,
        toolCall: {
          toolCallId,
          kind: 'read',
          status: 'pending',
          rawInput: { file_path: `${toolCallId}.ts` },
          content: [],
        },
      })
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[read('a', 1), read('b', 2), read('awaiting', 3)]}
        approvalFor={(id) =>
          id === 'awaiting' ? <button type="button">Allow</button> : null
        }
      />
    )
    const row = container.querySelector('[data-position="3"]')
    expect(row?.textContent).toContain('awaiting.ts')
    expect(row?.contains(screen.getByRole('button', { name: 'Allow' }))).toBe(
      true
    )
    expect(screen.getByText('2 reads')).toBeTruthy()
  })

  it('renders unknown entity, content and tool content variants generically', () => {
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.Unknown,
            position: 1,
          }),
          entity({
            type: DevboxEntityType.AgentMessage,
            position: 2,
            message: {
              content: [acpContentBlock({ type: 'hologram', beam: 42 })],
            },
          }),
          entity({
            type: DevboxEntityType.ToolCall,
            position: 3,
            toolCall: {
              toolCallId: 'tc',
              title: 'Mystery tool',
              status: 'failed',
              content: [acpToolCallContent({ type: 'widget', size: 3 })],
            },
          }),
        ]}
      />
    )
    expect(screen.getByText('UNKNOWN entity')).toBeTruthy()
    expect(screen.getByText('hologram content')).toBeTruthy()
    expect(container.textContent).toContain('"beam": 42')
    fireEvent.click(screen.getByText('Mystery tool'))
    expect(screen.getByText('widget tool content')).toBeTruthy()
    expect(container.querySelectorAll('[data-entity="generic"]')).toHaveLength(
      3
    )
  })

  it('attributes Codex guardian reviews to the reviewer', () => {
    renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.ToolCall,
            position: 1,
            toolCall: {
              toolCallId: 'guardian_assessment:r1',
              title: 'Guardian Review',
              kind: 'think',
              status: 'completed',
              content: [],
            },
          }),
          entity({
            type: DevboxEntityType.ToolCall,
            position: 2,
            toolCall: {
              toolCallId: 'guardian_assessment:r2',
              title: 'Guardian Review',
              kind: 'think',
              status: 'failed',
              content: [],
            },
          }),
        ]}
      />
    )
    expect(screen.getByText('Approved by Codex reviewer')).toBeTruthy()
    expect(screen.getByText('Not approved by Codex reviewer')).toBeTruthy()
    expect(screen.queryByText('Guardian Review')).toBeNull()
    expect(screen.queryByText('think')).toBeNull()
  })

  it('labels a workbench MCP call with its integration and action', () => {
    renderTranscript(
      <McpToolIndexContext
        value={mcpToolIndex([
          {
            name: 'github_gh_close_pull_request',
            toolType: WorkbenchToolType.Github,
            workbenchToolId: 'wt-gh',
            workbenchToolName: 'gh',
          },
        ])}
      >
        <DevboxTranscript
          entities={[
            entity({
              type: DevboxEntityType.ToolCall,
              position: 1,
              toolCall: {
                toolCallId: 'toolu_1',
                title: 'mcp__plural-workbench__github_gh_close_pull_request',
                kind: 'other',
                status: 'completed',
                rawInput: { pull_request: 3 },
                content: [],
              },
            }),
          ]}
        />
      </McpToolIndexContext>
    )
    expect(screen.getByText('GitHub')).toBeTruthy()
    expect(screen.getByText('close pull request')).toBeTruthy()
    expect(
      screen.queryByText(/mcp__plural-workbench__github_gh_close_pull_request/)
    ).toBeNull()
  })

  it('puts a subagent in place of the tool call that spawned it', () => {
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.AgentMessage,
            position: 1,
            message: { content: [text('delegating')] },
          }),
          entity({
            type: DevboxEntityType.ToolCall,
            position: 2,
            toolCall: {
              toolCallId: 'task-1',
              title: 'Explore the repo',
              kind: 'think',
              status: 'in_progress',
              content: [],
            },
          }),
          entity({
            type: DevboxEntityType.AgentMessage,
            position: 3,
            message: { content: [text('done')] },
          }),
        ]}
        subagents={[
          {
            id: 'thread-child',
            sessionId: 'parent/subagent/task-1',
            parentToolCallId: 'task-1',
          } as never,
        ]}
        renderSubagent={(s) => <span>card {s.id}</span>}
      />
    )
    expect(kindsOf(container)).toEqual([
      'agent-message',
      'subagent',
      'agent-message',
    ])
    expect(screen.getByText('card thread-child')).toBeTruthy()
  })

  it('puts every subagent a tool call spawned in its place', () => {
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.ToolCall,
            position: 1,
            toolCall: {
              toolCallId: 'call-1',
              title: 'subagent',
              kind: 'other',
              status: 'in_progress',
              content: [],
            },
          }),
          entity({
            type: DevboxEntityType.AgentMessage,
            position: 2,
            message: { content: [text('done')] },
          }),
        ]}
        subagents={[
          {
            id: 'a',
            sessionId: 'p/subagent/call-1/0',
            parentToolCallId: 'call-1',
          } as never,
          {
            id: 'b',
            sessionId: 'p/subagent/call-1/1',
            parentToolCallId: 'call-1',
          } as never,
        ]}
        renderSubagent={(s) => <span>card {s.id}</span>}
      />
    )
    expect(kindsOf(container)).toEqual([
      'subagent',
      'subagent',
      'agent-message',
    ])
    expect(screen.getByText('card a')).toBeTruthy()
    expect(screen.getByText('card b')).toBeTruthy()
  })

  it('puts a subagent in place of the session message that starts it', () => {
    const { container } = renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.SessionMessage,
            position: 1,
            sessionMessage: { toSessionId: 'child', content: [text('go')] },
          }),
          entity({
            type: DevboxEntityType.AgentMessage,
            position: 2,
            message: { content: [text('done')] },
          }),
          entity({
            type: DevboxEntityType.SessionMessage,
            position: 3,
            sessionMessage: { toSessionId: 'child', content: [text('more')] },
          }),
        ]}
        subagents={[
          {
            id: 'thread-child',
            sessionId: 'child',
            title: 'Researcher',
          } as never,
        ]}
        renderSubagent={(s) => <span>card {s.id}</span>}
      />
    )
    expect(kindsOf(container)).toEqual([
      'subagent',
      'agent-message',
      'session-message',
    ])
    expect(screen.getByText('card thread-child')).toBeTruthy()
  })

  it('holds back subagents nothing loaded spawned until the transcript is complete', () => {
    const subagents = [{ id: 'early', sessionId: 'p/subagent/call-0' } as never]
    const props = {
      entities: [
        entity({
          type: DevboxEntityType.AgentMessage,
          position: 9,
          message: { content: [text('later work')] },
        }),
      ],
      subagents,
      renderSubagent: (s: { id: string }) => <span>card {s.id}</span>,
    }
    const partial = renderTranscript(
      <DevboxTranscript
        {...props}
        complete={false}
      />
    )
    expect(screen.getByText('later work')).toBeTruthy()
    expect(screen.queryByText('card early')).toBeNull()
    partial.unmount()

    const loading = renderTranscript(
      <DevboxTranscript
        {...props}
        entities={[]}
        complete={false}
        empty={<span>Loading transcript…</span>}
      />
    )
    expect(screen.getByText('Loading transcript…')).toBeTruthy()
    expect(screen.queryByText('card early')).toBeNull()
    loading.unmount()

    renderTranscript(<DevboxTranscript {...props} />)
    expect(screen.getByText('card early')).toBeTruthy()
  })

  it("answers an approval for a spawning call under it, beside the subagents' cards", () => {
    const placements: TranscriptPlacement[] = []
    renderTranscript(
      <DevboxTranscript
        entities={[
          entity({
            type: DevboxEntityType.ToolCall,
            position: 1,
            toolCall: {
              toolCallId: 'task-1',
              title: 'Explore the repo',
              kind: 'think',
              status: 'pending',
              content: [],
            },
          }),
        ]}
        approvalFor={(id) =>
          id === 'task-1' ? <button type="button">Allow</button> : null
        }
        subagents={[{ id: 'child', parentToolCallId: 'task-1' } as never]}
        renderSubagent={(s) => <span>card {s.id}</span>}
        renderUnplaced={(placed) => {
          placements.push(placed)
          return null
        }}
      />
    )
    expect(screen.getByRole('button', { name: 'Allow' })).toBeTruthy()
    expect(screen.getByText('card child')).toBeTruthy()
    expect([...placements[0].approvals]).toEqual(['task-1'])
    expect([...placements[0].subagents]).toEqual(['child'])
  })

  it('reports what it placed, so the rest can be shown after it, even when empty', () => {
    const subagents = [{ id: 'early', sessionId: 'p/subagent/call-0' } as never]
    renderTranscript(
      <DevboxTranscript
        entities={[]}
        complete={false}
        subagents={subagents}
        renderSubagent={(s) => <span>card {s.id}</span>}
        approvalFor={() => <button type="button">Allow</button>}
        empty={<span>Loading transcript…</span>}
        renderUnplaced={({ approvals, subagents }) => (
          <span>
            unplaced {approvals.size}/{subagents.size}
          </span>
        )}
      />
    )
    expect(screen.getByText('Loading transcript…')).toBeTruthy()
    expect(screen.getByText('unplaced 0/0')).toBeTruthy()
  })
})

describe('linked images', () => {
  it('opens an image the box saved out of the transcript', () => {
    const openFile = vi.fn()
    // what the daemon leaves in place of an inline screenshot
    const block = acpContentBlock({
      type: 'resource_link',
      uri: 'file:///home/devbox/.devbox/images/ab12.png',
      name: 'ab12.png',
      mimeType: 'image/png',
      size: 120000,
    })
    render(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxFileOpenContext value={{ openFile }}>
          <ContentBlockView block={block} />
        </DevboxFileOpenContext>
      </ThemeProvider>
    )
    fireEvent.click(screen.getByRole('button', { name: /ab12\.png/ }))
    expect(openFile).toHaveBeenCalledWith(
      '/home/devbox/.devbox/images/ab12.png'
    )
  })
})
