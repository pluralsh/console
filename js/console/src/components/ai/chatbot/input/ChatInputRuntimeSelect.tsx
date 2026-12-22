import { Toast } from '@pluralsh/design-system'
import {
  ChatThreadTinyFragment,
  useUpdateChatThreadMutation,
} from 'generated/graphql'

import { AIAgentRuntimesSelector } from 'components/ai/agent-runs/AIAgentRuntimesSelector.tsx'

export function ChatInputRuntimeSelect({
  currentThread,
}: {
  currentThread: ChatThreadTinyFragment
}) {
  const [
    updateThread,
    { loading: updateThreadLoading, error: updateThreadError },
  ] = useUpdateChatThreadMutation()

  const currentRuntimeId = currentThread?.session?.runtime?.id

  const onRuntimeChange = (runtimeId: string | null) => {
    if (runtimeId !== currentRuntimeId)
      updateThread({
        variables: {
          id: currentThread.id,
          attributes: {
            summary: currentThread.summary,
            session: { runtimeId },
          },
        },
      })
  }

  return (
    <>
      <AIAgentRuntimesSelector
        type="minimal"
        allowDeselect
        updateLoading={updateThreadLoading}
        selectedRuntimeId={currentRuntimeId}
        setSelectedRuntimeId={(runtimeId) => onRuntimeChange(runtimeId ?? null)}
      />
      <Toast
        show={!!updateThreadError}
        severity="danger"
        position="bottom"
        marginBottom="medium"
      >
        Error updating thread settings.
      </Toast>
    </>
  )
}
