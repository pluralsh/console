import { ApolloError } from '@apollo/client'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  heldFirstPrompt,
  newPromptId,
  PendingPrompt,
  PendingPromptLookup,
  pendingFailureMessage,
  releaseFirstPrompt,
} from './devboxPendingPrompts'
import { isInstanceStartingError } from './devboxErrors'

// Like the composer draft, a failed or unacknowledged prompt must survive closing the pane during recovery.
const heldPrompts = new Map<string, PendingPrompt[]>()

function initialPrompts(threadId: string) {
  const held = heldPrompts.get(threadId) ?? []
  const first = heldFirstPrompt(threadId)
  return first && !held.some((p) => p.promptId === first.promptId)
    ? [first, ...held]
    : held
}

// Prompts the user sent from this thread's composer that the box hasn't
// echoed yet. `send` runs the mutation with the prompt's id, which is what
// matches the box's message to the one shown here.
export function usePendingPrompts(
  threadId: string,
  send: (prompt: {
    promptId: string
    text: string
    files: File[]
  }) => Promise<unknown>,
  unavailable = false
) {
  const [all, setPending] = useState<PendingPrompt[]>(() =>
    initialPrompts(threadId)
  )
  // a thread just started here brings its first prompt along
  const [seededFor, setSeededFor] = useState(threadId)
  if (seededFor !== threadId) {
    setSeededFor(threadId)
    const added = initialPrompts(threadId).filter(
      (prompt) => !all.some((p) => p.promptId === prompt.promptId)
    )
    if (added.length) setPending((cur) => [...cur, ...added])
  }
  // the list belongs to a thread: another one starts empty
  const pending = useMemo(
    () => all.filter((p) => p.threadId === threadId),
    [all, threadId]
  )
  useEffect(() => {
    const held = pending.filter((p) => p.state !== 'sending')
    if (held.length) heldPrompts.set(threadId, held)
    else heldPrompts.delete(threadId)
  }, [threadId, pending])
  const sendRef = useRef(send)
  useEffect(() => {
    sendRef.current = send
  }, [send])

  const update = useCallback(
    (promptId: string, patch: Partial<PendingPrompt>) =>
      setPending((cur) =>
        cur.map((p) => (p.promptId === promptId ? { ...p, ...patch } : p))
      ),
    []
  )

  const run = useCallback(
    (prompt: PendingPrompt) => {
      update(prompt.promptId, { state: 'sending', error: undefined })
      return sendRef
        .current(prompt)
        .then(() => update(prompt.promptId, { state: 'sent' }))
        .catch((e: ApolloError | Error) =>
          update(prompt.promptId, {
            state: 'failed',
            error: pendingFailureMessage(e, isInstanceStartingError(e)),
          })
        )
    },
    [update]
  )

  const submit = useCallback(
    (text: string, files: File[]) => {
      if (unavailable) return
      const prompt: PendingPrompt = {
        threadId,
        promptId: newPromptId(),
        text,
        files,
        state: 'sending',
      }
      setPending((cur) => [...cur, prompt])
      void run(prompt)
    },
    [run, threadId, unavailable]
  )

  const lookup: PendingPromptLookup = useMemo(
    () => ({
      unavailable,
      get: (promptId) => pending.find((p) => p.promptId === promptId),
      retry: (promptId) => {
        const prompt = pending.find((p) => p.promptId === promptId)
        if (prompt && !unavailable) void run(prompt)
      },
      dismiss: (promptId) => {
        releaseFirstPrompt(promptId)
        setPending((cur) => cur.filter((p) => p.promptId !== promptId))
      },
    }),
    [pending, run, unavailable]
  )

  // a prompt the transcript or the queue now shows no longer needs holding, except a first prompt, which only its
  // message settles (see holdFirstPrompt)
  const settle = useCallback(
    (echoed: Set<string>, queued: Set<string>) =>
      setPending((cur) => {
        const done = (p: PendingPrompt) =>
          p.state === 'sent' &&
          (echoed.has(p.promptId) || (!p.first && queued.has(p.promptId)))
        cur.filter(done).forEach((p) => releaseFirstPrompt(p.promptId))
        const next = cur.filter((p) => !done(p))
        return next.length === cur.length ? cur : next
      }),
    []
  )

  return { pending, submit, lookup, settle }
}
