import {
  AgentRuntimeType,
  DevboxAgentType,
  useCompatibleDevboxInstancesQuery,
  useImportAgentRunToDevboxMutation,
} from 'generated/graphql'
import {
  Button,
  ListBoxItem,
  Modal,
  PackageIcon,
  Select,
} from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { useState } from 'react'
import { useNavigate } from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
} from 'routes/workbenchesRoutesConsts'
import { useTheme } from 'styled-components'

function devboxAgentForRuntime(
  type?: AgentRuntimeType | null
): DevboxAgentType | null {
  if (!type) return null

  return (
    Object.values(DevboxAgentType).find((agent) => agent === `${type}`) ?? null
  )
}

export function AIAgentRunDevboxButton({
  runId,
  runtimeType,
  hasSession,
}: {
  runId: string
  runtimeType?: AgentRuntimeType | null
  hasSession: boolean
}) {
  const { spacing } = useTheme()
  const navigate = useNavigate()
  const agent = devboxAgentForRuntime(runtimeType)
  const [open, setOpen] = useState(false)
  const [instanceId, setInstanceId] = useState<string | null>(null)
  const { data, loading, error: loadError } = useCompatibleDevboxInstancesQuery(
    {
      variables: { agent: agent ?? DevboxAgentType.Claude },
      skip: !open || !hasSession || !agent,
      fetchPolicy: 'network-only',
    }
  )
  const instances = data?.compatibleDevboxInstances?.flatMap((instance) =>
    instance ? [instance] : []
  )
  const [importRun, { loading: importing, error }] =
    useImportAgentRunToDevboxMutation()

  if (!hasSession || !agent) return null

  const selected =
    (instanceId && instances?.find((instance) => instance.id === instanceId)
      ?.id) ||
    instances?.[0]?.id ||
    null
  const close = () => {
    setOpen(false)
    setInstanceId(null)
  }

  return (
    <>
      <Button
        small
        secondary
        startIcon={<PackageIcon />}
        onClick={() => {
          setInstanceId(null)
          setOpen(true)
        }}
      >
        Open in devbox
      </Button>
      <Modal
        header="Open in a devbox"
        open={open}
        onClose={close}
        size="large"
        actions={
          <>
            <Button
              secondary
              onClick={close}
            >
              Cancel
            </Button>
            <Button
              loading={importing}
              disabled={!selected || loading}
              onClick={() => {
                if (!selected) return
                importRun({
                  variables: { runId, instanceId: selected },
                  onCompleted: (result) => {
                    const thread = result.importAgentRunToDevbox

                    if (!thread?.instance?.workbench?.id) return
                    navigate(
                      getWorkbenchDevboxInstanceAbsPath({
                        workbenchId: thread.instance.workbench.id,
                        instanceId: thread.instance.id,
                        threadId: thread.id,
                      })
                    )
                  },
                })
              }}
            >
              Import
            </Button>
          </>
        }
      >
        <div
          css={{
            display: 'flex',
            flexDirection: 'column',
            gap: spacing.medium,
          }}
        >
          {(error || loadError) && <GqlError error={error || loadError} />}
          <span>
            Continue this agent session on a running devbox. The instance
            checks out the run&apos;s repository, then resumes the uploaded
            session there.
          </span>
          {loading && !data ? (
            <span>Loading running instances…</span>
          ) : !instances?.length ? (
            <span>No running compatible instances. Start a devbox first.</span>
          ) : (
            <Select
              label="Devbox instance"
              selectedKey={selected}
              onSelectionChange={(key) => setInstanceId(`${key}`)}
            >
              {instances.map((instance) => (
                <ListBoxItem
                  key={instance.id}
                  label={instance.name || instance.id.slice(0, 8)}
                  description={[
                    instance.workbench?.name,
                    instance.devbox?.name,
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                />
              ))}
            </Select>
          )}
        </div>
      </Modal>
    </>
  )
}
