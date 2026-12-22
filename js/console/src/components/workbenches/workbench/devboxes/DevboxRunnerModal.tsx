import { Button, Flex, Modal } from '@pluralsh/design-system'
import { DistroProviderIcon } from 'components/utils/ClusterDistro'
import { DevboxFragment } from 'generated/graphql'
import { ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { getAiSettingsDevboxAbsPath } from 'routes/settingsRoutesConst'
import styled from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { agentLabel } from './devboxStartForm'
import { devboxResources } from './devboxSizing'

// The runner an instance is on, at a glance, without leaving the instance;
// its full settings are a link away
export function DevboxRunnerModal({
  devbox,
  open,
  onClose,
}: {
  devbox: DevboxFragment
  open: boolean
  onClose: () => void
}) {
  const cluster = devbox.cluster
  const agents = (devbox.agents ?? []).filter(isNonNullable)
  const repos = (devbox.allowedRepositories ?? []).filter(isNonNullable)
  const rows: [string, ReactNode][] = [
    ['Status', devbox.status],
    [
      'Cluster',
      cluster?.name && (
        <Flex
          gap="xsmall"
          align="center"
        >
          <DistroProviderIcon
            distro={cluster.distro}
            provider={cluster.provider?.name}
            size={14}
          />
          {cluster.name}
        </Flex>
      ),
    ],
    [
      'Size',
      devboxResources(devbox.resources)
        .map(({ label }) => label)
        .join(' · '),
    ],
    [
      'Agents',
      agents
        .map((a) => `${agentLabel(a.type)}${a.default ? ' (default)' : ''}`)
        .join(', '),
    ],
    ['Image', devbox.image && <CodeSC>{devbox.image}</CodeSC>],
    ['Browser', devbox.browser ? 'Enabled' : 'Off'],
    ['Max instances', devbox.maxInstances ? `${devbox.maxInstances}` : null],
    [
      'Repositories',
      repos.length ? repos.join(', ') : 'Any the workbench can reach',
    ],
    [
      'Last heartbeat',
      devbox.lastHeartbeatAt && (
        <span title={formatDateTime(devbox.lastHeartbeatAt)}>
          {fromNow(devbox.lastHeartbeatAt)}
        </span>
      ),
    ],
  ]

  return (
    <Modal
      open={open}
      onClose={onClose}
      header={devbox.name}
      size="large"
      actions={
        <Flex gap="small">
          <Button
            secondary
            onClick={onClose}
          >
            Close
          </Button>
          <Button
            as={Link}
            to={getAiSettingsDevboxAbsPath(devbox.id)}
          >
            Runner settings
          </Button>
        </Flex>
      }
    >
      <ListSC>
        {rows
          .filter(([, value]) => !!value)
          .map(([label, value]) => (
            <RowSC key={label}>
              <dt>{label}</dt>
              <dd>{value}</dd>
            </RowSC>
          ))}
      </ListSC>
    </Modal>
  )
}

const ListSC = styled.dl({ margin: 0 })

const RowSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  display: 'grid',
  gap: theme.spacing.medium,
  gridTemplateColumns: '140px 1fr',
  padding: `${theme.spacing.xsmall} 0`,
  '& + &': { borderTop: theme.borders.default },
  dt: { color: theme.colors['text-xlight'] },
  dd: {
    color: theme.colors.text,
    margin: 0,
    minWidth: 0,
    wordBreak: 'break-word',
  },
}))

const CodeSC = styled.code(({ theme }) => ({
  ...theme.partials.text.code,
  fontSize: 12,
}))
