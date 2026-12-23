import {
  FloatingFocusManager,
  FloatingPortal,
  useDismiss,
  useInteractions,
} from '@floating-ui/react'
import {
  Button,
  Card,
  Flex,
  useFloatingDropdown,
} from '@pluralsh/design-system'
import { DistroProviderIcon } from 'components/utils/ClusterDistro'
import { DevboxFragment } from 'generated/graphql'
import { ReactNode, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { getAiSettingsDevboxAbsPath } from 'routes/settingsRoutesConst'
import styled, { useTheme } from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { agentLabel } from './devboxStartForm'
import { devboxResources } from './devboxSizing'

const DROPDOWN_WIDTH = 380

// The runner's name in the instance header, opening a dropdown under it with
// the runner's basics; its full settings are a link away
export function DevboxRunnerDropdown({ devbox }: { devbox: DevboxFragment }) {
  const theme = useTheme()
  const ref = useRef<HTMLButtonElement>(null)
  const [open, setOpen] = useState(false)
  const { floating, triggerRef } = useFloatingDropdown({
    triggerRef: ref,
    placement: 'left',
    width: DROPDOWN_WIDTH,
    minWidth: DROPDOWN_WIDTH,
    minHeight: 0,
    maxHeight: 480,
    sizeToContent: true,
    open,
    onOpenChange: setOpen,
  })
  const {
    refs: { setFloating },
    strategy,
    x,
    y,
  } = floating
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useDismiss(floating.context),
  ])

  return (
    <>
      <TriggerSC
        ref={triggerRef}
        type="button"
        aria-haspopup="dialog"
        aria-expanded={open}
        {...getReferenceProps({ onClick: () => setOpen(!open) })}
      >
        {devbox.name}
      </TriggerSC>
      {open && (
        <FloatingPortal id={theme.portals.default.id}>
          <FloatingFocusManager
            context={floating.context}
            modal={false}
          >
            <PanelSC
              ref={setFloating}
              role="dialog"
              aria-label={`Runner ${devbox.name}`}
              fillLevel={1}
              style={{ position: strategy, left: x ?? 0, top: y ?? 0 }}
              {...getFloatingProps()}
            >
              <RunnerDetails devbox={devbox} />
              <FooterSC>
                <Button
                  small
                  secondary
                  as={Link}
                  to={getAiSettingsDevboxAbsPath(devbox.id)}
                >
                  Runner settings
                </Button>
              </FooterSC>
            </PanelSC>
          </FloatingFocusManager>
        </FloatingPortal>
      )}
    </>
  )
}

function RunnerDetails({ devbox }: { devbox: DevboxFragment }) {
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
            size={12}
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
  )
}

const TriggerSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  font: 'inherit',
  cursor: 'pointer',
  color: theme.colors['text-light'],
  '&:hover, &[aria-expanded="true"]': {
    color: theme.colors.text,
    textDecoration: 'underline',
  },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const PanelSC = styled(Card)(({ theme }) => ({
  boxShadow: theme.boxShadows.moderate,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  overflowY: 'auto',
  padding: `${theme.spacing.xsmall} ${theme.spacing.medium}`,
  zIndex: theme.zIndexes.selectPopover,
}))

const FooterSC = styled.div(({ theme }) => ({
  borderTop: theme.borders.default,
  display: 'flex',
  justifyContent: 'flex-end',
  padding: `${theme.spacing.small} 0 ${theme.spacing.xsmall}`,
}))

const ListSC = styled.dl({ margin: 0 })

const RowSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'grid',
  gap: theme.spacing.medium,
  gridTemplateColumns: '100px 1fr',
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
