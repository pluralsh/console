import {
  DevboxAgentType,
  DevboxInstanceFragment,
  useCreateDevboxThreadMutation,
  usePromptDevboxThreadMutation,
} from 'generated/graphql'
import { useCallback } from 'react'
import { holdFirstPrompt, newPromptId } from './devboxPendingPrompts'
import { mergeNewThreads } from './devboxThreadsCache'

export type DevboxSessionStart = {
  agent: DevboxAgentType
  model?: Nullable<string>
  configOptions?: Record<string, Nullable<string>>
  text?: string
  files?: File[]
}

// starts a thread and resolves to its id. A text-only first prompt rides on
// the create call, so the box queues it right after session/new; attachments,
// which thread creation can't carry, follow in a separate prompt
export function useStartDevboxThread(
  instance: Nullable<DevboxInstanceFragment>
) {
  const [create, createState] = useCreateDevboxThreadMutation()
  const [prompt, promptState] = usePromptDevboxThreadMutation()
  const instanceId = instance?.id

  const start = useCallback(
    async ({
      agent,
      model,
      configOptions = {},
      text = '',
      files = [],
    }: DevboxSessionStart) => {
      if (!instanceId) return null
      const options = Object.entries(configOptions)
        .filter((e): e is [string, string] => !!e[1])
        .map(([configId, value]) => ({ configId, value }))
      const inline = !files.length && !!text
      // chosen here, so the thread can show the prompt as sent until the box's message carrying it arrives
      const promptId = text || files.length ? newPromptId() : null
      const { data } = await create({
        variables: {
          instanceId,
          attributes: {
            agent,
            ...(model ? { model } : {}),
            ...(options.length ? { configOptions: options } : {}),
            ...(inline ? { prompt: text, promptId } : {}),
          },
        },
        // the view resolves the selected thread from the instance's threads:
        // add it there at once rather than waiting on a refetch of the instance
        update: (cache, { data }) => {
          const thread = data?.createDevboxThread
          if (thread) mergeNewThreads(cache, instanceId, [thread])
        },
        refetchQueries: ['DevboxInstance'],
      })
      const id = data?.createDevboxThread?.id
      if (!id) return null
      if (!promptId) return id
      if (!inline)
        await prompt({
          variables: {
            id,
            prompt: text || null,
            promptId,
            ...(files.length ? { attachments: files } : {}),
          },
        })
      holdFirstPrompt({ threadId: id, promptId, text, files, state: 'sent' })
      return id
    },
    [create, instanceId, prompt]
  )

  return {
    start,
    loading: createState.loading || promptState.loading,
    error: createState.error ?? promptState.error,
  }
}
