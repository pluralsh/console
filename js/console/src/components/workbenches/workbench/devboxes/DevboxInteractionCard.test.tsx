import { styledThemeDark } from '@pluralsh/design-system'
import { cleanup, fireEvent, render, screen } from '@testing-library/react'
import {
  DevboxElicitationAction,
  DevboxInteractionFragment,
  DevboxInteractionKind,
  DevboxInteractionState,
  DevboxToolCallFragment,
  WorkbenchToolType,
} from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import {
  answeredHeading,
  DevboxInteractionCard,
  elicitationContent,
  elicitationOutcome,
  inlineQuestions,
  isQuestion,
  multiChoices,
  recommendedFirst,
  validateElicitation,
} from './DevboxInteractionCard'
import { McpToolIndexContext, mcpToolIndex } from './devboxIntegrations'
import { TextWithCode } from './DevboxQuestionList'

const interaction = (
  i: Partial<DevboxInteractionFragment>
): DevboxInteractionFragment => ({
  id: 'i1',
  externalId: 'ext',
  kind: DevboxInteractionKind.Permission,
  state: DevboxInteractionState.Pending,
  ...i,
})

const renderCard = (
  i: DevboxInteractionFragment,
  toolCall?: DevboxToolCallFragment
) => {
  const onRespond = vi.fn()
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxInteractionCard
        interaction={i}
        toolCall={toolCall}
        onRespond={onRespond}
      />
    </ThemeProvider>
  )
  return onRespond
}

// the options of a question, each with whether it's picked
const options = (role: 'radio' | 'checkbox') =>
  screen
    .getAllByRole<HTMLInputElement>(role)
    .map((c) => [c.labels?.[0]?.textContent?.trim(), c.checked])

const schema = {
  properties: {
    name: { type: 'string', title: 'Name', minLength: 2 },
    count: { type: 'integer', title: 'Count', minimum: 1, maximum: 5 },
    email: { type: 'string', title: 'Email', format: 'email' },
    confirm: { type: 'boolean', title: 'Confirm' },
  },
  required: ['name', 'count'],
}

describe('DevboxInteractionCard', () => {
  it('keeps a question that expired in a restart answerable, and says the answer goes to the thread', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        state: DevboxInteractionState.Expired,
        title: 'Rewrite the PR description?',
        requestedSchema: {
          properties: { note: { type: 'string', title: 'Note' } },
        },
      })
    )
    expect(screen.getByText(/restarted before this was answered/)).toBeTruthy()
    fireEvent.change(screen.getByLabelText('Note'), {
      target: { value: 'go' },
    })
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).toHaveBeenCalled()
  })

  it('shows an answered request without a form', () => {
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        state: DevboxInteractionState.Answered,
        title: 'Rewrite the PR description?',
      })
    )
    expect(screen.queryByText('Submit')).toBeNull()
    expect(screen.queryByText(/restarted before this was answered/)).toBeNull()
  })

  it('names the integration a workbench MCP permission request would reach', () => {
    const call: DevboxToolCallFragment = {
      toolCallId: 'tc-mcp',
      title: 'mcp__plural-workbench__github_gh_close_pull_request',
      rawInput: { pull_request: 3 },
    }
    render(
      <ThemeProvider theme={styledThemeDark}>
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
          <DevboxInteractionCard
            interaction={interaction({ title: 'Allow tool' })}
            toolCall={call}
            onRespond={vi.fn()}
          />
        </McpToolIndexContext>
      </ThemeProvider>
    )
    const title = screen.getByText('close pull request').closest('p')
    expect(title?.textContent).toContain('on GitHub (gh)')
  })

  it('names the MCP server for tools without an integration', () => {
    renderCard(interaction({ title: 'Allow tool' }), {
      toolCallId: 'tc-mcp',
      title: 'mcp__devbox__list_pull_requests',
      rawInput: {},
    })
    expect(
      screen.getByText('list_pull_requests').closest('p')?.textContent
    ).toContain('on the devbox MCP server')
  })

  it('shows the command a permission request would run', () => {
    renderCard(interaction({ title: 'Run command' }), {
      toolCallId: 'tc-1',
      kind: 'execute',
      rawInput: { command: 'git push --force', cwd: '/home/dev/console' },
    } as DevboxToolCallFragment)
    expect(
      document.querySelector('[data-preview="command"]')?.textContent
    ).toContain('git push --force')
    expect(screen.getByText('in /home/dev/console')).toBeTruthy()
  })

  it("shows a subagent's command from the interaction when its transcript isn't loaded", () => {
    render(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxInteractionCard
          interaction={interaction({
            title: 'Bash',
            toolCall: {
              toolCallId: 'tc-1',
              kind: 'execute',
              rawInput: { command: 'ls -la' },
            } as DevboxToolCallFragment,
          })}
          onRespond={vi.fn()}
        />
      </ThemeProvider>
    )
    expect(
      document.querySelector('[data-preview="command"]')?.textContent
    ).toContain('ls -la')
  })

  it('drops the preview once answered, leaving it to the transcript', () => {
    renderCard(
      interaction({
        title: 'Run command',
        state: DevboxInteractionState.Answered,
      }),
      {
        toolCallId: 'tc-1',
        kind: 'execute',
        rawInput: { command: 'git push --force' },
      } as DevboxToolCallFragment
    )
    expect(document.querySelector('[data-preview="command"]')).toBeNull()
  })

  it('answers a permission request with the chosen option or cancel', () => {
    const onRespond = renderCard(
      interaction({
        title: 'Run rm -rf build?',
        options: [
          { optionId: 'allow', name: 'Allow once', kind: 'allow_once' },
          { optionId: 'reject', name: 'Reject', kind: 'reject_once' },
        ],
      })
    )
    expect(screen.getByText('Run rm -rf build?')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Allow once' }))
    expect(onRespond).toHaveBeenLastCalledWith({ optionId: 'allow' })
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }))
    expect(onRespond).toHaveBeenLastCalledWith({ cancelled: true })
  })

  it('steps through a form elicitation one question at a time, validating each before moving on', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: schema,
      })
    )
    // only the first question is shown, with the step count and no Submit yet
    expect(screen.getByText('1 of 4')).toBeTruthy()
    expect(screen.getByLabelText('Name')).toBeTruthy()
    expect(screen.queryByLabelText('Count')).toBeNull()
    expect(screen.queryByRole('button', { name: 'Submit' })).toBeNull()
    // required questions can't be skipped
    expect(screen.queryByRole('button', { name: 'Skip' })).toBeNull()

    fireEvent.click(screen.getByRole('button', { name: 'Next' }))
    expect(screen.getByText('Required')).toBeTruthy()
    expect(screen.getByText('1 of 4')).toBeTruthy()

    fireEvent.change(screen.getByLabelText('Name'), {
      target: { value: 'Ada' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Next' }))
    expect(screen.getByText('2 of 4')).toBeTruthy()
    fireEvent.change(screen.getByLabelText('Count'), {
      target: { value: '3' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Next' }))

    // optional questions can be skipped, dropping what was typed
    expect(screen.getByText('3 of 4')).toBeTruthy()
    fireEvent.change(screen.getByLabelText('Email'), {
      target: { value: 'not-an-email' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Skip' }))

    expect(screen.getByText('4 of 4')).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Next' })).toBeNull()
    fireEvent.click(screen.getByText('Confirm'))
    fireEvent.click(screen.getByRole('button', { name: 'Submit' }))
    expect(onRespond).toHaveBeenCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ name: 'Ada', count: 3, confirm: true }),
    })
  })

  it('moves between questions with the arrows, keeping answers, and returns to the first unanswered one on submit', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: schema,
      })
    )
    const prev = screen.getByRole('button', { name: 'Previous question' })
    const next = screen.getByRole('button', { name: 'Next question' })
    expect((prev as HTMLButtonElement).disabled).toBe(true)

    fireEvent.change(screen.getByLabelText('Name'), {
      target: { value: 'Ada' },
    })
    fireEvent.click(next)
    fireEvent.click(next)
    fireEvent.click(next)
    expect(screen.getByText('4 of 4')).toBeTruthy()
    expect((next as HTMLButtonElement).disabled).toBe(true)

    fireEvent.click(screen.getByRole('button', { name: 'Submit' }))
    expect(onRespond).not.toHaveBeenCalled()
    expect(screen.getByText('2 of 4')).toBeTruthy()
    expect(screen.getByText('Required')).toBeTruthy()

    fireEvent.click(prev)
    expect((screen.getByLabelText('Name') as HTMLInputElement).value).toBe(
      'Ada'
    )
  })

  it("keeps Submit usable on the last question so it can show that question's error", () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: {
          properties: {
            name: { type: 'string', title: 'Name' },
            code: { type: 'string', title: 'Code', minLength: 3 },
          },
          required: ['name', 'code'],
        },
      })
    )
    fireEvent.change(screen.getByLabelText('Name'), {
      target: { value: 'Ada' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Next' }))
    fireEvent.change(screen.getByLabelText('Code'), {
      target: { value: 'ab' },
    })
    const submit = screen.getByRole('button', {
      name: 'Submit',
    }) as HTMLButtonElement
    expect(submit.disabled).toBe(false)
    fireEvent.click(submit)
    expect(onRespond).not.toHaveBeenCalled()
    expect(screen.getByText('At least 3 characters')).toBeTruthy()
  })

  it("doesn't send a skipped question's default as its answer", () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: {
          properties: {
            env: { type: 'string', title: 'Env', default: 'prod' },
            notify: { type: 'boolean', title: 'Notify', default: true },
            note: { type: 'string', title: 'Note' },
          },
        },
      })
    )
    fireEvent.click(screen.getByRole('button', { name: 'Skip' }))
    fireEvent.click(screen.getByRole('button', { name: 'Skip' }))
    fireEvent.change(screen.getByLabelText('Note'), {
      target: { value: 'hi' },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Submit' }))
    expect(onRespond).toHaveBeenCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ note: 'hi' }),
    })
  })

  it('never turns the Next button clicked into the Submit button, which would submit before the last question', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: {
          properties: {
            a: { type: 'string', title: 'A' },
            b: { type: 'string', title: 'B' },
          },
        },
      })
    )
    const next = screen.getByRole('button', { name: 'Next' })
    expect(next.getAttribute('type')).toBe('button')
    fireEvent.click(next)
    expect(screen.getByText('2 of 2')).toBeTruthy()
    // in a browser React re-renders during the click, before its default action: a reused element would be the
    // submit button by then, and submit the form
    expect(screen.getByRole('button', { name: 'Submit' })).not.toBe(next)
    expect(next.isConnected).toBe(false)
    expect(onRespond).not.toHaveBeenCalled()
  })

  it('shows no step controls for a single question', () => {
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: {
          properties: { note: { type: 'string', title: 'Note' } },
        },
      })
    )
    expect(screen.queryByText('1 of 1')).toBeNull()
    expect(screen.queryByRole('button', { name: 'Next question' })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Skip' })).toBeNull()
    expect(screen.getByRole('button', { name: 'Submit' })).toBeTruthy()
  })

  it('declines or cancels an elicitation', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: schema,
      })
    )
    fireEvent.click(screen.getByRole('button', { name: 'Decline' }))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Decline,
    })
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Cancel,
    })
  })

  it('only links out to http(s) URLs for URL elicitations', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.UrlElicitation,
        url: 'javascript:alert(1)',
      })
    )
    expect(
      screen.getByText('Open link').closest('a')?.getAttribute('href')
    ).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: "I'm done" }))
    expect(onRespond).toHaveBeenCalledWith({
      action: DevboxElicitationAction.Accept,
    })
  })

  it('shows who answered instead of a form once resolved', () => {
    renderCard(
      interaction({
        state: DevboxInteractionState.Answered,
        answeredBy: { id: 'u', name: 'Grace', email: 'g@x.io' },
        options: [{ optionId: 'allow', name: 'Allow' }],
      })
    )
    expect(screen.getByText(/by Grace/)).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Allow' })).toBeNull()
  })
})

describe('validateElicitation', () => {
  it('checks types, bounds and formats', () => {
    expect(
      validateElicitation(schema, {
        name: 'A',
        count: '9',
        email: 'nope',
      })
    ).toEqual({
      name: 'At least 2 characters',
      count: 'At most 5',
      email: 'Enter an email address',
    })
    expect(validateElicitation(schema, { name: 'Ada', count: '1.5' })).toEqual({
      count: 'Enter a whole number',
    })
    expect(
      elicitationContent(schema, { name: 'Ada', count: '2', email: '' })
    ).toEqual({ name: 'Ada', count: 2 })
  })
})

describe('recommendedFirst', () => {
  it('moves the recommended option to the top and keeps the rest in order', () => {
    const labels = recommendedFirst([
      { label: 'Commit only' },
      { label: 'Leave it' },
      { label: 'Append a section (Recommended)' },
    ])?.map((c) => c.label)
    expect(labels).toEqual([
      'Append a section (Recommended)',
      'Commit only',
      'Leave it',
    ])
  })

  it('leaves options without a recommendation alone', () => {
    const choices = [{ label: 'b' }, { label: 'a' }]
    expect(recommendedFirst(choices)).toEqual(choices)
    expect(recommendedFirst(undefined)).toBeUndefined()
  })
})

describe('multi-select questions', () => {
  // what claude-agent-acp sends for an AskUserQuestion with multiSelect
  const multiSchema = {
    properties: {
      question_0: {
        type: 'array',
        title: 'Areas',
        items: {
          anyOf: [
            { const: 'UI', title: 'UI' },
            { const: 'API (Recommended)', title: 'API (Recommended)' },
            { const: 'Docs', title: 'Docs' },
          ],
        },
      },
    },
    required: ['question_0'],
  }

  it('offers the choices as checkboxes, recommended first', () => {
    expect(
      multiChoices(multiSchema.properties.question_0)?.map((c) => c.value)
    ).toEqual(['API (Recommended)', 'UI', 'Docs'])
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: multiSchema,
      })
    )
    expect(options('checkbox')).toEqual([
      ['API Recommended', false],
      ['UI', false],
      ['Docs', false],
    ])
    expect(screen.queryByRole('radio')).toBeNull()
    // with no question text of its own, the title is the question
    expect(screen.getByText('Areas')).toBeTruthy()
    expect(screen.getByText('Select all that apply')).toBeTruthy()
    expect(screen.queryByRole('textbox')).toBeNull()
  })

  it('offers a single choice as radios, picked one at a time', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: {
          properties: {
            question_0: {
              type: 'string',
              title: 'Which env first?',
              oneOf: [
                { const: 'prod', title: 'Prod' },
                { const: 'dev', title: 'Dev (Recommended)' },
              ],
            },
          },
          required: ['question_0'],
        },
      })
    )
    expect(screen.queryByRole('combobox')).toBeNull()
    expect(screen.queryByRole('checkbox')).toBeNull()
    expect(options('radio')).toEqual([
      ['Dev Recommended', false],
      ['Prod', false],
    ])
    fireEvent.click(screen.getByRole('radio', { name: 'Dev Recommended' }))
    fireEvent.click(screen.getByRole('radio', { name: 'Prod' }))
    expect(options('radio')).toEqual([
      ['Dev Recommended', false],
      ['Prod', true],
    ])
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).toHaveBeenCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ question_0: 'prod' }),
    })
  })

  it('submits the picked choices as a list, and requires one', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: multiSchema,
      })
    )
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).not.toHaveBeenCalled()
    fireEvent.click(screen.getByRole('checkbox', { name: 'Docs' }))
    fireEvent.click(screen.getByRole('checkbox', { name: 'UI' }))
    expect(options('checkbox')).toEqual([
      ['API Recommended', false],
      ['UI', true],
      ['Docs', true],
    ])
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).toHaveBeenCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ question_0: ['UI', 'Docs'] }),
    })
  })

  it('validates and encodes lists', () => {
    expect(validateElicitation(multiSchema, { question_0: [] })).toEqual({
      question_0: 'Pick at least one',
    })
    expect(elicitationContent(multiSchema, { question_0: ['UI'] })).toEqual({
      question_0: ['UI'],
    })
    expect(elicitationContent(multiSchema, { question_0: [] })).toEqual({})
  })
})

describe('the other option', () => {
  // claude-agent-acp pairs each question with an optional free text field
  const otherSchema = {
    properties: {
      question_0: {
        type: 'string',
        title: 'Task type',
        oneOf: [
          { const: 'explore', title: 'Explore code' },
          { const: 'fix', title: 'Fix a bug' },
        ],
      },
      question_0_custom: {
        type: 'string',
        title: 'Other',
        description:
          'Type your own answer, or add a note to the option you chose above (optional).',
      },
    },
  }

  it('offers the free text field as the last option, not a field of its own', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        message: 'Which kind of task?',
        requestedSchema: otherSchema,
      })
    )
    // the question stands alone, without its short header
    expect(screen.queryByText('Task type')).toBeNull()
    expect(screen.getByText('Which kind of task?')).toBeTruthy()
    expect(
      screen.getByRole('radiogroup', { name: 'Which kind of task?' })
    ).toBeTruthy()
    expect(screen.queryByText(/Type your own answer/)).toBeNull()
    const other = screen.getByRole('textbox', { name: 'Something else' })
    expect(other.getAttribute('placeholder')).toBe('Something else')
    expect(options('radio')).toEqual([
      ['Explore code', false],
      ['Fix a bug', false],
      ['Something else', false],
    ])

    // typing an answer of one's own unpicks the option, and picking one clears what was typed
    fireEvent.click(screen.getByRole('radio', { name: 'Fix a bug' }))
    fireEvent.change(other, { target: { value: 'write docs' } })
    expect(options('radio')).toEqual([
      ['Explore code', false],
      ['Fix a bug', false],
      ['Something else', true],
    ])
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ question_0_custom: 'write docs' }),
    })
    fireEvent.click(screen.getByRole('radio', { name: 'Explore code' }))
    expect((other as HTMLInputElement).value).toBe('')
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ question_0: 'explore' }),
    })
  })

  it('shows several questions without the stock message or their short headers', () => {
    const { question_0, question_0_custom } = otherSchema.properties
    const message = 'Please answer the following questions.'
    const several = {
      question_0: { ...question_0, description: 'Which kind of task?' },
      question_0_custom,
      question_1: {
        ...question_0,
        title: 'Follow up',
        description: 'What next?',
      },
    }
    const kind = DevboxInteractionKind.FormElicitation
    renderCard(
      // the daemon titles a question with a copy of its message
      interaction({
        kind,
        title: message,
        message,
        requestedSchema: { properties: several },
      })
    )
    expect(screen.getByText('Which kind of task?')).toBeTruthy()
    expect(screen.queryByText(message)).toBeNull()
    expect(screen.queryByText('Task type')).toBeNull()
    expect(screen.queryByText('Follow up')).toBeNull()
  })

  describe('several questions', () => {
    const { question_0, question_0_custom } = otherSchema.properties
    const requestedSchema = {
      properties: {
        question_0: { ...question_0, description: 'Which kind of task?' },
        question_0_custom,
        question_1: { ...question_0, description: 'What next?' },
      },
    }
    const button = (name: string) =>
      screen.getByRole<HTMLButtonElement>('button', { name })
    const renderSeveral = () =>
      renderCard(
        interaction({
          kind: DevboxInteractionKind.FormElicitation,
          requestedSchema,
        })
      )

    it('asks them one at a time and submits the answers together', () => {
      const onRespond = renderSeveral()
      expect(screen.getByText('1 of 2')).toBeTruthy()
      expect(screen.queryByText('What next?')).toBeNull()
      expect(button('Previous question').disabled).toBe(true)
      expect(button('Next').disabled).toBe(true)

      fireEvent.click(screen.getByRole('radio', { name: 'Fix a bug' }))
      fireEvent.click(button('Next'))
      expect(onRespond).not.toHaveBeenCalled()
      expect(screen.getByText('2 of 2')).toBeTruthy()
      expect(screen.queryByText('Which kind of task?')).toBeNull()
      expect(document.activeElement).toBe(screen.getByText('What next?'))
      expect(button('Next question').disabled).toBe(true)

      // going back keeps the answer
      fireEvent.click(button('Previous question'))
      expect(options('radio')[1]).toEqual(['Fix a bug', true])
      fireEvent.click(button('Next question'))
      fireEvent.click(screen.getByRole('radio', { name: 'Explore code' }))
      fireEvent.click(button('Submit'))
      expect(onRespond).toHaveBeenCalledExactlyOnceWith({
        action: DevboxElicitationAction.Accept,
        content: JSON.stringify({ question_0: 'fix', question_1: 'explore' }),
      })
    })

    it('skips one question and keeps the rest', () => {
      const onRespond = renderSeveral()
      fireEvent.click(screen.getByRole('radio', { name: 'Fix a bug' }))
      fireEvent.click(button('Next'))
      fireEvent.click(screen.getByRole('radio', { name: 'Explore code' }))
      fireEvent.click(button('Skip'))
      expect(onRespond).toHaveBeenCalledExactlyOnceWith({
        action: DevboxElicitationAction.Accept,
        content: JSON.stringify({ question_0: 'fix' }),
      })
    })

    it('declines when every question is skipped, so the agent carries on', () => {
      const onRespond = renderSeveral()
      fireEvent.click(button('Skip'))
      expect(onRespond).not.toHaveBeenCalled()
      fireEvent.click(button('Skip'))
      expect(onRespond).toHaveBeenCalledExactlyOnceWith({
        action: DevboxElicitationAction.Decline,
      })
    })
  })

  it('shows a question once, as its own heading, though its title repeats it', () => {
    const message = 'Which kind of task?'
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        title: message,
        message,
        requestedSchema: otherSchema,
      })
    )
    expect(screen.getAllByText(message)).toHaveLength(1)
    expect(screen.queryByText('The agent needs input')).toBeNull()
  })

  it('marks a question as needing input until it is answered, but not an approval', () => {
    const note = () => screen.queryByText('Needs your input')
    const question = {
      kind: DevboxInteractionKind.FormElicitation,
      message: 'Which kind of task?',
      requestedSchema: otherSchema,
    }
    renderCard(interaction(question))
    expect(note()).toBeTruthy()
    // it sits above the card, not in it
    expect(note()?.closest('[data-interaction]')).toBeNull()
    cleanup()

    renderCard(
      interaction({
        ...question,
        state: DevboxInteractionState.Answered,
        response: { action: 'accept', content: { question_0: 'fix' } },
      })
    )
    expect(note()).toBeNull()
    cleanup()

    renderCard(interaction({ title: 'Run a command' }))
    expect(note()).toBeNull()
  })

  it('explains the options and tags the recommended one', () => {
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        message: 'Which env?',
        requestedSchema: {
          properties: {
            question_0: {
              type: 'string',
              oneOf: [
                {
                  const: 'a',
                  title: 'Dev (Recommended)',
                  description: 'Safe.',
                },
                { const: 'b', title: 'Prod' },
              ],
            },
          },
        },
      })
    )
    expect(screen.getByText('Recommended')).toBeTruthy()
    expect(screen.queryByText(/\(Recommended\)/)).toBeNull()
    expect(screen.getByText('Safe.')).toBeTruthy()
    // a lone question has nothing to page through
    expect(screen.queryByText('1 of 1')).toBeNull()
    expect(screen.queryByRole('button', { name: 'Cancel' })).toBeNull()
  })

  it("keeps the message of another tool's form", () => {
    const { question_0 } = otherSchema.properties
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        message: 'Set up the deploy',
        requestedSchema: {
          properties: { env: question_0, region: { type: 'string' } },
        },
      })
    )
    expect(screen.getByText('Set up the deploy')).toBeTruthy()
    expect(screen.getByText('Task type')).toBeTruthy()
  })

  it('keeps the picked option when the Other input is only tabbed through', () => {
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: otherSchema,
      })
    )
    fireEvent.click(screen.getByRole('radio', { name: 'Fix a bug' }))
    fireEvent.focus(screen.getByRole('textbox', { name: 'Something else' }))
    expect(options('radio')[1]).toEqual(['Fix a bug', true])
  })

  it("shows the Other field's error, which has no field of its own to sit under", () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        requestedSchema: {
          properties: {
            ...otherSchema.properties,
            question_0_custom: {
              ...otherSchema.properties.question_0_custom,
              minLength: 5,
            },
          },
        },
      })
    )
    fireEvent.change(screen.getByRole('textbox', { name: 'Something else' }), {
      target: { value: 'ab' },
    })
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).not.toHaveBeenCalled()
    expect(screen.getByText('At least 5 characters')).toBeTruthy()
  })

  it('shows what was typed as the answer, under the question the form asked', () => {
    expect(
      elicitationOutcome(
        otherSchema,
        { action: 'accept', content: { question_0_custom: 'write docs' } },
        'Which kind of task?'
      )
    ).toEqual({
      kind: 'answered',
      answers: [
        {
          key: 'question_0',
          question: 'Which kind of task?',
          answers: [{ label: 'write docs', other: true }],
        },
      ],
    })
    expect(
      elicitationOutcome(otherSchema, {
        action: 'accept',
        content: { question_0: 'fix', question_0_custom: 'the flaky one' },
      })
    ).toEqual({
      kind: 'answered',
      answers: [
        {
          key: 'question_0',
          question: 'Task type',
          answers: [{ label: 'Fix a bug', other: false }],
          notes: 'the flaky one',
        },
      ],
    })
  })
})

describe('inline code', () => {
  const codeIn = (el: HTMLElement) =>
    [...el.querySelectorAll('code')].map((c) => c.textContent)
  const requestedSchema = {
    properties: {
      question_0: {
        type: 'string',
        title: 'File',
        oneOf: [
          { const: 'Edit `cron.yaml`', title: 'Edit `cron.yaml`' },
          { const: 'Neither', title: 'Neither' },
        ],
      },
    },
  }

  it('renders backticked text in a pending question and its options as code', () => {
    const onRespond = renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        message: 'Should it touch `.github/workflows`?',
        requestedSchema,
      })
    )
    expect(codeIn(document.body)).toEqual(['.github/workflows', 'cron.yaml'])
    // the value sent back is the option as the agent wrote it
    fireEvent.click(screen.getByRole('radio', { name: /cron.yaml/ }))
    fireEvent.click(screen.getByText('Submit'))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ question_0: 'Edit `cron.yaml`' }),
    })
  })

  it('renders backticked text in an answered question and its answer as code', () => {
    renderCard(
      interaction({
        kind: DevboxInteractionKind.FormElicitation,
        state: DevboxInteractionState.Answered,
        message: 'Should it touch `.github/workflows`?',
        requestedSchema,
        response: {
          action: 'accept',
          content: { question_0: 'Edit `cron.yaml`' },
        },
      })
    )
    expect(codeIn(document.body)).toEqual(['.github/workflows', 'cron.yaml'])
    expect(document.body.textContent).not.toContain('`')
  })

  it.each([
    ['an unpaired ` backtick', [], 'an unpaired ` backtick'],
    ['``a`b`` and `c`', ['a`b', 'c'], 'a`b and c'],
    ['``` and **bold**', [], '``` and **bold**'],
  ])('leaves anything but a code span as written: %s', (text, code, shown) => {
    const { container } = render(
      <ThemeProvider theme={styledThemeDark}>
        <TextWithCode text={text} />
      </ThemeProvider>
    )
    expect(codeIn(container)).toEqual(code)
    expect(container.textContent).toBe(shown)
  })
})

describe('answered questions', () => {
  // what claude-agent-acp sends for an AskUserQuestion: one field per question, its options as oneOf (single) or
  // items.anyOf (multiSelect)
  const askSchema = {
    properties: {
      question_0: {
        type: 'string',
        title: 'Which default?',
        oneOf: [
          { const: 'opt-in', title: 'Opt-in flag (Recommended)' },
          { const: 'restrict', title: 'Restrict by default' },
        ],
      },
      question_1: {
        type: 'array',
        title: 'What should this include?',
        items: {
          anyOf: [
            { const: 'elixir', title: 'Elixir core' },
            { const: 'go', title: 'Go CRD' },
            { const: 'docs', title: 'Docs' },
          ],
        },
      },
      question_2: { type: 'string', title: 'Anything else?' },
    },
  }

  const answered = (response: Record<string, unknown>) =>
    interaction({
      kind: DevboxInteractionKind.FormElicitation,
      state: DevboxInteractionState.Answered,
      title: 'Asking for your input',
      requestedSchema: askSchema,
      response,
    })

  it('pairs each question with the labels of what was chosen', () => {
    expect(
      elicitationOutcome(askSchema, {
        action: 'accept',
        content: {
          question_0: 'restrict',
          question_1: ['elixir', 'docs'],
          question_2: 'dual write for now',
        },
      })
    ).toEqual({
      kind: 'answered',
      answers: [
        {
          key: 'question_0',
          question: 'Which default?',
          answers: [{ label: 'Restrict by default', other: false }],
        },
        {
          key: 'question_1',
          question: 'What should this include?',
          answers: [
            { label: 'Elixir core', other: false },
            { label: 'Docs', other: false },
          ],
        },
        {
          key: 'question_2',
          question: 'Anything else?',
          answers: [{ label: 'dual write for now', other: true }],
        },
      ],
    })
  })

  it('reads content sent as json, skips unanswered questions and keeps answers outside the schema', () => {
    expect(
      elicitationOutcome(askSchema, {
        action: 'ACCEPT',
        content: JSON.stringify({ question_0: 'opt-in', notes: 'see thread' }),
      })
    ).toEqual({
      kind: 'answered',
      answers: [
        {
          key: 'question_0',
          question: 'Which default?',
          answers: [{ label: 'Opt-in flag (Recommended)', other: false }],
        },
        {
          key: 'notes',
          question: 'notes',
          answers: [{ label: 'see thread', other: true }],
        },
      ],
    })
  })

  it('reports a declined or dismissed question', () => {
    expect(elicitationOutcome(askSchema, { action: 'decline' })).toEqual({
      kind: 'declined',
    })
    expect(elicitationOutcome(askSchema, { action: 'cancel' })).toEqual({
      kind: 'cancelled',
    })
    expect(elicitationOutcome(askSchema, null)).toEqual({
      kind: 'answered',
      answers: [],
    })
  })

  it('shows the questions and the choices made once answered, with no form left to fill', () => {
    renderCard(
      answered({
        action: 'accept',
        content: { question_0: 'restrict', question_1: ['go', 'docs'] },
      })
    )

    expect(screen.getByText('Which default?')).toBeTruthy()
    expect(screen.getByText('Restrict by default')).toBeTruthy()
    expect(screen.getByText('What should this include?')).toBeTruthy()
    expect(screen.getByText('Go CRD')).toBeTruthy()
    expect(screen.getByText('Docs')).toBeTruthy()
    // the options that weren't chosen aren't shown as answers, and nothing is submittable
    expect(screen.queryByText('Opt-in flag (Recommended)')).toBeNull()
    expect(screen.queryByText('Elixir core')).toBeNull()
    expect(screen.queryByRole('button', { name: /submit/i })).toBeNull()
    // several answers are listed one to a line
    expect(screen.getAllByRole('listitem').map((l) => l.textContent)).toEqual([
      'Go CRD',
      'Docs',
    ])
    // who answered stands in for the title and status chip
    expect(screen.queryByText('Asking for your input')).toBeNull()
    // the question and the answer are each labeled, once for the card
    const text = document.querySelector('[data-answers]')?.textContent
    expect(text).toContain(
      'Agent askedWhich default?AnsweredRestrict by default'
    )
    expect(screen.getAllByText('Agent asked')).toHaveLength(1)
    expect(screen.getAllByText('Answered')).toHaveLength(1)
  })

  it('drops the recommended tag from a picked option, but not from what was typed', () => {
    const typed = 'Keep (Recommended) in the label'
    const answer = (content: object) => {
      renderCard(
        interaction({
          kind: DevboxInteractionKind.FormElicitation,
          state: DevboxInteractionState.Answered,
          message: 'Which default?',
          requestedSchema: {
            properties: {
              question_0: {
                type: 'string',
                oneOf: [{ const: 'a', title: 'Opt-in (Recommended)' }],
              },
              question_0_custom: { type: 'string' },
            },
          },
          response: { action: 'accept', content },
        })
      )
      const text = document.querySelector('[data-answer]')?.textContent
      cleanup()
      return text
    }
    expect(answer({ question_0: 'a' })).toBe('Opt-in')
    expect(answer({ question_0_custom: typed })).toBe(typed)
  })

  it('says who answered: you, a teammate, or the autonomy setting', () => {
    const answeredBy = { id: 'u', name: 'Grace', email: 'g@x.io' }
    expect(answeredHeading({ answeredBy }, 'u')).toBe('You answered')
    expect(answeredHeading({ answeredBy }, 'me')).toBe('Answered by Grace')
    expect(answeredHeading({ answeredByPolicy: 'autonomy:full' }, 'me')).toBe(
      'Answered by full autonomy'
    )
    expect(answeredHeading({}, undefined)).toBe('Answered')
  })

  it('says when a question was declined', () => {
    renderCard(answered({ action: 'decline' }))
    expect(screen.getByText('Declined')).toBeTruthy()
  })

  it('treats forms and links as questions, and approvals as not', () => {
    expect(
      isQuestion(interaction({ kind: DevboxInteractionKind.FormElicitation }))
    ).toBe(true)
    expect(
      isQuestion(interaction({ kind: DevboxInteractionKind.UrlElicitation }))
    ).toBe(true)
    expect(
      isQuestion(interaction({ kind: DevboxInteractionKind.Permission }))
    ).toBe(false)
    expect(
      isQuestion(interaction({ kind: DevboxInteractionKind.McpApproval }))
    ).toBe(false)
  })
})

describe('inlineQuestions', () => {
  const thread = { id: 't1', sessionId: 's1', title: null }
  const q = (id: string, i: Partial<DevboxInteractionFragment>) =>
    interaction({
      id,
      kind: DevboxInteractionKind.FormElicitation,
      thread,
      ...i,
    })
  const own = (i: DevboxInteractionFragment) =>
    !i.thread?.id || i.thread.id === 't1'

  it("places this thread's questions, answered or pending, at the tool call that asked them", () => {
    const answered = q('a', {
      toolCallId: 'call-a',
      state: DevboxInteractionState.Answered,
    })
    const pending = q('p', {
      toolCallId: 'call-p',
      state: DevboxInteractionState.Pending,
    })

    const placed = inlineQuestions(
      [answered, pending],
      own,
      new Set(['call-a', 'call-p']),
      new Set()
    )

    expect(placed.get('call-a')).toBe(answered)
    expect(placed.get('call-p')).toBe(pending)
  })

  it("leaves out questions it can't place, other threads' questions, approvals, and calls already answered as approvals", () => {
    const notLoaded = q('n', { toolCallId: 'call-n' })
    const noCall = q('x', { toolCallId: null })
    const subagent = q('s', {
      toolCallId: 'call-s',
      thread: { id: 't2', sessionId: 's2', title: null },
    })
    const approval = interaction({
      id: 'ap',
      kind: DevboxInteractionKind.Permission,
      toolCallId: 'call-ap',
      thread,
    })
    const dupe = q('d', { toolCallId: 'call-d' })

    const placed = inlineQuestions(
      [notLoaded, noCall, subagent, approval, dupe],
      own,
      new Set(['call-s', 'call-ap', 'call-d']),
      new Set(['call-d'])
    )

    expect(placed.size).toBe(0)
  })
})
