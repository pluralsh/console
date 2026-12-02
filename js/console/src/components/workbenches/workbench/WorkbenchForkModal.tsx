import { Button, Flex, FormField, Input, Modal } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Body2P } from 'components/utils/typography/Text'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import {
  useForkWorkbenchMutation,
  WorkbenchTinyFragment,
} from 'generated/graphql'
import { FormEvent, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { getWorkbenchAbsPath } from 'routes/workbenchesRoutesConsts'

const COPIED = [
  'Configuration, system prompt, budget and coding agent settings',
  'Tools, skills, saved prompts and policies',
  'Webhook triggers, cron schedules and attached devboxes',
  'Read and write permissions',
]

export function WorkbenchForkModal({
  workbench,
  open,
  onClose,
}: {
  workbench: Nullable<Pick<WorkbenchTinyFragment, 'id' | 'name'>>
  open: boolean
  onClose: () => void
}) {
  const navigate = useNavigate()
  const { popToast } = useSimpleToast()
  // null until edited, so the suggested name tracks the workbench being forked
  const [edited, setEdited] = useState<string | null>(null)
  const name = edited ?? (workbench ? `${workbench.name}-fork` : '')

  const [forkWorkbench, { loading, error, reset }] = useForkWorkbenchMutation({
    awaitRefetchQueries: true,
    refetchQueries: ['Workbenches'],
    onCompleted: ({ forkWorkbench }) => {
      close()
      popToast({
        content: `forked ${workbench?.name ?? 'workbench'} into ${forkWorkbench?.name}`,
        severity: 'success',
      })
      if (forkWorkbench?.id) navigate(getWorkbenchAbsPath(forkWorkbench.id))
    },
  })

  const close = () => {
    reset()
    setEdited(null)
    onClose()
  }

  const trimmed = name.trim()
  const onSubmit = (e: FormEvent) => {
    e.preventDefault()
    if (!workbench || !trimmed || loading) return
    forkWorkbench({ variables: { id: workbench.id, name: trimmed } })
  }

  return (
    <Modal
      asForm
      formProps={{ onSubmit }}
      open={open}
      onClose={close}
      header="Fork workbench"
      size="large"
      actions={
        <Flex gap="small">
          <Button
            secondary
            type="button"
            onClick={close}
          >
            Cancel
          </Button>
          <Button
            type="submit"
            disabled={!trimmed}
            loading={loading}
          >
            Fork workbench
          </Button>
        </Flex>
      }
    >
      <Flex
        direction="column"
        gap="medium"
      >
        <Body2P $color="text-light">
          This creates a new workbench copied from{' '}
          <strong>{workbench?.name ?? 'this workbench'}</strong>, including:
        </Body2P>
        <ul css={{ margin: 0, paddingLeft: 20, listStyle: 'disc' }}>
          {COPIED.map((item) => (
            <li key={item}>
              <Body2P $color="text-light">{item}</Body2P>
            </li>
          ))}
        </ul>
        <Body2P $color="text-light">
          Job history, memory and knowledge are not copied, and chatbots are
          left out since a channel can only belong to one workbench. You'll
          become the bot user and the actor for the copied webhooks and crons.
          The original workbench is unchanged.
        </Body2P>
        <FormField
          label="Name"
          required
        >
          <Input
            autoFocus
            placeholder="New workbench name"
            value={name}
            onChange={(e) => setEdited(e.currentTarget.value)}
          />
        </FormField>
        {error && <GqlError error={error} />}
      </Flex>
    </Modal>
  )
}
