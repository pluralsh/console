import { DevboxEntityType, DevboxToolCallFragment } from 'generated/graphql'
import { useApolloClient } from '@apollo/client'
import { useEffect } from 'react'

export type AskedQuestion = {
  question: string
  header?: string
  options: string[]
  multiSelect: boolean
}

export type QuestionAnswer = {
  question: AskedQuestion
  // what was picked, in order; `other` marks free text that isn't an option
  answers: { label: string; other: boolean }[]
  notes?: string
}

const isRecord = (v: unknown): v is Record<string, unknown> =>
  !!v && typeof v === 'object' && !Array.isArray(v)

// a question tool call (claude's AskUserQuestion) carries its questions in its
// input: [{ question, header, options: [{ label, description }], multiSelect }]
export function askedQuestions(
  toolCall: Pick<DevboxToolCallFragment, 'rawInput'>
): AskedQuestion[] | null {
  const raw = toolCall.rawInput
  if (!isRecord(raw) || !Array.isArray(raw.questions)) return null
  const questions = raw.questions.flatMap((q): AskedQuestion[] =>
    isRecord(q) && typeof q.question === 'string' && q.question
      ? [
          {
            question: q.question,
            header: typeof q.header === 'string' ? q.header : undefined,
            options: Array.isArray(q.options)
              ? q.options.flatMap((o) =>
                  isRecord(o) && typeof o.label === 'string' ? [o.label] : []
                )
              : [],
            multiSelect: q.multiSelect === true,
          },
        ]
      : []
  )
  return questions.length ? questions : null
}

const TRAILER =
  /["']?\.?\s*(Read the answers carefully|You can now continue)[\s\S]*$/

// the tool answers in prose: `"<question>"="<answer>" notes: <text>, "<next>"="…"`,
// followed by a reminder to read the answers. Each question's answer runs up to
// the next question's marker.
export function questionAnswers(
  questions: AskedQuestion[],
  output: string
): QuestionAnswer[] | null {
  const markers = questions.map((q) => `"${q.question}"="`)
  const starts: number[] = []
  let from = 0
  for (const marker of markers) {
    const at = output.indexOf(marker, from)
    starts.push(at)
    if (at >= 0) from = at + marker.length
  }
  const parsed = questions.flatMap((question, i): QuestionAnswer[] => {
    if (starts[i] < 0) return []
    const begin = starts[i] + markers[i].length
    const next = starts.slice(i + 1).find((s) => s >= 0)
    let segment = output.slice(begin, next ?? output.length)
    if (next === undefined) segment = segment.replace(TRAILER, '')
    segment = segment.replace(/[\s,]+$/, '')
    const close = segment.search(/"(?=\s+notes:|\s*$|[,.]\s*$)/)
    const value = close >= 0 ? segment.slice(0, close) : segment
    const rest = close >= 0 ? segment.slice(close + 1) : ''
    const notes = rest
      .match(/^\s+notes:\s*([\s\S]*)$/)?.[1]
      ?.replace(/[\s,.]+$/, '')
      .trim()
    return [
      {
        question,
        answers: splitAnswer(question, value),
        notes: notes || undefined,
      },
    ]
  })
  return parsed.length ? parsed : null
}

// multi select answers come back comma joined; options may hold commas
// themselves, so match whole option labels before falling back to free text
function splitAnswer(question: AskedQuestion, value: string) {
  const text = value.trim()
  if (!text) return []
  const option = (label: string) => ({
    label,
    other: !question.options.includes(label),
  })
  if (!question.multiSelect || question.options.includes(text))
    return [option(text)]
  const answers: { label: string; other: boolean }[] = []
  let rest = text
  while (rest) {
    const label = [...question.options]
      .sort((a, b) => b.length - a.length)
      .find((l) => rest === l || rest.startsWith(`${l}, `))
    if (!label) {
      answers.push(option(rest))
      break
    }
    answers.push(option(label))
    rest = rest.slice(label.length).replace(/^, /, '')
  }
  return answers
}

// the question tool calls still waiting on an answer that no known request asks: the transcript shows the agent
// asking, but the form it's blocked on never reached the client (its delta lost, or dropped by an older query)
export function unmatchedQuestionCalls(
  entities: {
    type?: Nullable<DevboxEntityType>
    toolCall?: Nullable<
      Pick<DevboxToolCallFragment, 'toolCallId' | 'status' | 'rawInput'>
    >
  }[],
  interactions: { toolCallId?: Nullable<string> }[]
): string[] {
  const known = new Set(interactions.map((i) => i.toolCallId))
  return entities.flatMap(({ type, toolCall }) =>
    type === DevboxEntityType.ToolCall &&
    toolCall?.toolCallId &&
    (toolCall.status === 'pending' || toolCall.status === 'in_progress') &&
    !known.has(toolCall.toolCallId) &&
    askedQuestions(toolCall)
      ? [toolCall.toolCallId]
      : []
  )
}

export const QUESTION_RECOVERY_DELAY_MS = 1_500
export const QUESTION_RECOVERY_INTERVAL_MS = 3_000
export const QUESTION_RECOVERY_ATTEMPTS = 10

// refetches the instance (and so its pending requests) while the transcript shows a question nothing can answer,
// so a lost or overwritten delta costs a moment rather than a reload. Bounded, for agents whose questions never
// become requests
export function useQuestionRecovery(unmatched: string[], enabled = true) {
  const client = useApolloClient()
  const key = unmatched.join(',')
  useEffect(() => {
    if (!enabled || !key) return
    let attempts = 0
    let timer: ReturnType<typeof setTimeout>
    const tick = (delay: number) => {
      timer = setTimeout(() => {
        attempts += 1
        client.refetchQueries({ include: ['DevboxInstance'] })
        if (attempts < QUESTION_RECOVERY_ATTEMPTS)
          tick(QUESTION_RECOVERY_INTERVAL_MS)
      }, delay)
    }
    tick(QUESTION_RECOVERY_DELAY_MS)
    return () => clearTimeout(timer)
  }, [client, enabled, key])
}
