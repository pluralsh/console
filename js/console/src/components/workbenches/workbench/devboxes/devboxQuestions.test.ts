import { describe, expect, it } from 'vitest'

import { DevboxEntityType } from 'generated/graphql'
import {
  askedQuestions,
  questionAnswers,
  unmatchedQuestionCalls,
} from './devboxQuestions'

const questions = askedQuestions({
  rawInput: {
    questions: [
      {
        question: 'Which renovate identity?',
        header: 'Renovate',
        options: [
          { label: 'Service account', description: '' },
          { label: 'Federated credential', description: '' },
        ],
        multiSelect: false,
      },
      {
        question: 'Which paths, if any?',
        header: 'Paths',
        options: [
          { label: 'Setup, rotation', description: '' },
          { label: 'Renovate', description: '' },
        ],
        multiSelect: true,
      },
    ],
  },
})!

describe('askedQuestions', () => {
  it('only reads tool calls carrying questions', () => {
    expect(askedQuestions({ rawInput: { command: 'ls' } })).toBeNull()
    expect(askedQuestions({ rawInput: { questions: [] } })).toBeNull()
    expect(questions.map((q) => q.options)).toEqual([
      ['Service account', 'Federated credential'],
      ['Setup, rotation', 'Renovate'],
    ])
  })
})

describe('questionAnswers', () => {
  it('reads options, multi select answers holding commas, and notes', () => {
    expect(
      questionAnswers(
        questions,
        'The user answered: "Which renovate identity?"="Federated credential" notes: scoped to prs, "Which paths, if any?"="Setup, rotation, Renovate". Read the answers carefully — they may request clarification, changes, or that you not proceed — and follow what they actually say.'
      )
    ).toEqual([
      {
        question: questions[0],
        answers: [{ label: 'Federated credential', other: false }],
        notes: 'scoped to prs',
      },
      {
        question: questions[1],
        answers: [
          { label: 'Setup, rotation', other: false },
          { label: 'Renovate', other: false },
        ],
        notes: undefined,
      },
    ])
  })

  it('marks free text answers, including ones with quotes', () => {
    const [answer] = questionAnswers(
      questions.slice(0, 1),
      'The user answered: "Which renovate identity?"="neither, drop the "bot" entirely". Read the answers carefully — and follow what they actually say.'
    )!
    expect(answer.answers).toEqual([
      { label: 'neither, drop the "bot" entirely', other: true },
    ])
  })

  it('is null when the output names none of the questions', () => {
    expect(questionAnswers(questions, 'User declined to answer')).toBeNull()
  })
})

describe('unmatchedQuestionCalls', () => {
  const ask = (toolCallId: string, status: string) => ({
    type: DevboxEntityType.ToolCall,
    toolCall: {
      toolCallId,
      status,
      rawInput: { questions: [{ question: 'Which?', options: [] }] },
    },
  })

  it('finds questions still waiting with no request to answer them', () => {
    expect(
      unmatchedQuestionCalls(
        [
          ask('t1', 'pending'),
          ask('t2', 'in_progress'),
          ask('t3', 'completed'),
          ask('t4', 'pending'),
          {
            type: DevboxEntityType.ToolCall,
            toolCall: { toolCallId: 't5', status: 'pending', rawInput: {} },
          },
        ],
        [{ toolCallId: 't4' }]
      )
    ).toEqual(['t1', 't2'])
  })
})
