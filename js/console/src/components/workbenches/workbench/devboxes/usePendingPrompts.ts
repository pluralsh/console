import { ApolloError } from '@apollo/client'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  newPromptId,
  PendingPrompt,
  PendingPromptLookup,
  pendingFailureMessage,
} from './devboxPendingPrompts'
import { isInstanceStartingError } from './devboxErrors'

// Prompts the user sent from this thread's composer that the box hasn't
// echoed yet. `send` runs the mutation with the prompt's id, which is what
// matches the box's message to the one shown here.
export function usePendingPrompts(
  threadId: string,
  send: (prompt: {
    promptId: string
    text: string
    files: File[]
  }) => Promise<unknown>
) {
  const [all, setPending] = useState<PendingPrompt[]>([])
  // the list belongs to a thread: another one starts empty
  const pending = useMemo(
    () => all.filter((p) => p.threadId === threadId),
    [all, threadId]
  )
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
    [run, threadId]
  )

  const lookup: PendingPromptLookup = useMemo(
    () => ({
      get: (promptId) => pending.find((p) => p.promptId === promptId),
      retry: (promptId) => {
        const prompt = pending.find((p) => p.promptId === promptId)
        if (prompt) void run(prompt)
      },
      dismiss: (promptId) =>
        setPending((cur) => cur.filter((p) => p.promptId !== promptId)),
    }),
    [pending, run]
  )

  // a prompt the transcript now shows no longer needs holding
  const settle = useCallback(
    (settled: Set<string>) =>
      setPending((cur) => {
        const next = cur.filter(
          (p) => !(p.state === 'sent' && settled.has(p.promptId))
        )
        return next.length === cur.length ? cur : next
      }),
    []
  )

  return { pending, submit, lookup, settle }
}
