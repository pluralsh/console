import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
} from 'react'
import {
  newPromptId,
  PendingPrompt,
  PendingPromptLookup,
  pendingFailureMessage,
  pendingForThread,
  subscribeToPrompts,
  updatePendingPrompts,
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
  }) => Promise<unknown>,
  unavailable = false
) {
  const pending = useSyncExternalStore(subscribeToPrompts, () =>
    pendingForThread(threadId)
  )
  // The keyed pane may reopen after a sent message has fallen off the newest page.
  const [prior] = useState(() => new WeakSet(pending))
  const sendRef = useRef(send)
  useEffect(() => {
    sendRef.current = send
  }, [send])

  const run = useCallback(async (prompt: PendingPrompt) => {
    const finish = (patch: Partial<PendingPrompt>) =>
      updatePendingPrompts(prompt.threadId, (current) =>
        current.map((p) => (p === prompt ? { ...p, ...patch } : p))
      )
    try {
      await sendRef.current(prompt)
      finish({ state: 'sent' })
    } catch (e) {
      const error = e instanceof Error ? e : null
      finish({
        state: 'failed',
        error: pendingFailureMessage(error, isInstanceStartingError(error)),
      })
    }
  }, [])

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
      updatePendingPrompts(threadId, (cur) => [...cur, prompt])
      void run(prompt)
    },
    [run, threadId, unavailable]
  )

  const lookup: PendingPromptLookup = useMemo(
    () => ({
      unavailable,
      get: (promptId) => pending.find((p) => p.promptId === promptId),
      retry: (promptId) => {
        if (unavailable) return
        const failed = pendingForThread(threadId).find(
          (p) => p.promptId === promptId
        )
        if (failed?.state !== 'failed') return
        const prompt = {
          ...failed,
          state: 'sending' as const,
          error: undefined,
        }
        updatePendingPrompts(threadId, (cur) =>
          cur.map((p) => (p === failed ? prompt : p))
        )
        void run(prompt)
      },
      dismiss: (promptId) =>
        updatePendingPrompts(threadId, (cur) =>
          cur.filter((p) => p.promptId !== promptId)
        ),
    }),
    [pending, run, threadId, unavailable]
  )

  // A real echo wins even if the response was lost. The startup queue is
  // temporary, so keep the first prompt until its message arrives.
  const settle = useCallback(
    (echoed: Set<string>, queued: Set<string>, hasMore = false) => {
      const done = pending.filter((p) => {
        if (echoed.has(p.promptId)) return true
        if (unavailable) return false
        if (!p.first && queued.has(p.promptId)) return true
        return hasMore && p.state === 'sent' && prior.has(p)
      })
      if (done.length)
        updatePendingPrompts(threadId, (cur) =>
          cur.filter((p) => !done.includes(p))
        )
    },
    [pending, prior, threadId, unavailable]
  )

  return { pending, submit, lookup, settle }
}
