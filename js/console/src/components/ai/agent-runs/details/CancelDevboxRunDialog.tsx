import { Confirm } from 'components/utils/Confirm'
import { useCancelAgentRunMutation } from 'generated/graphql'

export function CancelDevboxRunDialog({
  id,
  open,
  close,
}: {
  id: string
  open: boolean
  close: () => void
}) {
  const [cancel, { loading, error }] = useCancelAgentRunMutation({
    variables: { id },
    onCompleted: close,
  })
  return (
    <Confirm
      open={open}
      close={close}
      destructive
      title="Cancel this agent run?"
      text="If the devbox is starting or has a turn in progress, cancellation ends its instance and removes the live transcript. An idle instance with a bound thread can be resumed later."
      label="Cancel run"
      submit={() => cancel()}
      loading={loading}
      error={error}
    />
  )
}
