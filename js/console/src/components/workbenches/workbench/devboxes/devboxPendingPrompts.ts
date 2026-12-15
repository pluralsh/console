import {
  DevboxContentBlockType,
  DevboxEntityFragment,
  DevboxEntityType,
  DevboxThreadFragment,
} from 'generated/graphql'
import { createContext } from 'react'
import { v4 } from 'uuid'

// A prompt the user sent that the box hasn't echoed back yet. It's shown in
// the transcript at once, as the message it will become, and dropped when the
// box's own message (carrying the same promptId) arrives.
//   sending: the mutation is in flight
//   sent:    the box accepted it; its message is on the way
//   failed:  it didn't go; the user can send it again or dismiss it
export type PendingPromptState = 'sending' | 'sent' | 'failed'

export type PendingPrompt = {
  threadId: string
  promptId: string
  text: string
  files: File[]
  state: PendingPromptState
  error?: string
}

export type PendingPromptActions = {
  retry: (promptId: string) => void
  dismiss: (promptId: string) => void
}

export type PendingPromptLookup = {
  get: (promptId: string) => PendingPrompt | undefined
} & PendingPromptActions

export const PendingPromptContext = createContext<PendingPromptLookup | null>(
  null
)

const PENDING_PREFIX = 'pending-'

// the box accepts a plain identifier as a prompt id (it names the attachments directory)
export const newPromptId = () => v4()

export const isPendingEntity = (entity: Pick<DevboxEntityFragment, 'id'>) =>
  !!entity.id?.startsWith(PENDING_PREFIX)

// The box names a prompt's message `prompt-<promptId>`. Its live update carries only that name, not the prompt
// id (which only a full fetch adds), so the name is what matches it to the prompt shown here.
const PROMPT_MESSAGE_PREFIX = 'prompt-'

function promptOfMessage(
  e: Pick<DevboxEntityFragment, 'id' | 'message'>
): string | undefined {
  for (const id of [e.message?.messageId, e.id])
    if (id?.startsWith(PROMPT_MESSAGE_PREFIX))
      return id.slice(PROMPT_MESSAGE_PREFIX.length)
  return undefined
}

// the prompt ids the thread already shows: on its transcript, or on its queue
export function settledPromptIds(
  thread: Pick<DevboxThreadFragment, 'queuedPrompts'>,
  entities: DevboxEntityFragment[]
): Set<string> {
  const ids = new Set<string>()
  for (const e of entities) {
    if (e.type !== DevboxEntityType.UserMessage) continue
    const id = e.message?.promptId ?? promptOfMessage(e)
    if (id) ids.add(id)
  }
  for (const q of thread.queuedPrompts ?? []) if (q) ids.add(q.promptId)
  return ids
}

// the prompts still waiting on the box, with the ones it has shown dropped
export const unsettledPrompts = (
  pending: PendingPrompt[],
  settled: Set<string>
) => pending.filter((p) => !settled.has(p.promptId))

// Appends the unsettled prompts to the transcript as user messages. A prompt sent while a turn is running goes on
// the queue shelf (and so into `settled`) instead of the transcript.
export function withPendingPrompts(
  thread: Pick<DevboxThreadFragment, 'id' | 'sessionId' | 'queuedPrompts'>,
  entities: DevboxEntityFragment[],
  pending: PendingPrompt[]
): DevboxEntityFragment[] {
  const waiting = unsettledPrompts(pending, settledPromptIds(thread, entities))
  if (!waiting.length) return entities
  return [
    ...entities,
    ...waiting.map(
      (prompt): DevboxEntityFragment => ({
        __typename: 'DevboxEntity',
        id: `${PENDING_PREFIX}${prompt.promptId}`,
        sessionId: thread.sessionId ?? thread.id,
        type: DevboxEntityType.UserMessage,
        // after everything the box has: it numbers entities itself, and this one is replaced by its real one
        position: Number.MAX_SAFE_INTEGER,
        revision: null,
        settled: false,
        message: {
          messageId: `${PENDING_PREFIX}${prompt.promptId}`,
          promptId: prompt.promptId,
          content: [
            {
              __typename: 'DevboxTextContent' as const,
              type: DevboxContentBlockType.Text,
              text: prompt.text,
            },
            ...prompt.files.map((file) => ({
              __typename: 'DevboxResourceLinkContent' as const,
              type: DevboxContentBlockType.ResourceLink,
              uri: file.name,
              name: file.name,
            })),
          ],
        },
      })
    ),
  ]
}

// The message to show for a failed send. A box that's still starting isn't an error in the prompt.
export function pendingFailureMessage(
  error: Nullable<Error>,
  starting: boolean
): string {
  if (starting)
    return 'The box is still starting. Send it again once it is running.'
  return error?.message || 'Your message was not sent.'
}
