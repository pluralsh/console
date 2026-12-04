import {
  CheckOutlineIcon,
  ErrorIcon,
  MoonIcon,
  PlayIcon,
  Spinner,
  StopIcon,
  Tooltip,
  WarningIcon,
} from '@pluralsh/design-system'
import {
  DevboxForegroundState,
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'
import { ComponentType } from 'react'
import styled, { DefaultTheme, useTheme } from 'styled-components'
import { RESUMING_REASON } from './devboxIdle'

type StatusInput = Pick<
  DevboxInstanceTinyFragment,
  'status' | 'statusReason' | 'foregroundState'
>

// what an instance is doing, finer than its status: the gateway reports a box
// it's waking as provisioning with a "resuming" reason, and a live box with a
// thread waiting on someone needs attention whatever else it's doing
export type DevboxInstanceCondition =
  | 'needsYou'
  | 'running'
  | 'starting'
  | 'resuming'
  | 'snapshotting'
  | 'suspended'
  | 'completed'
  | 'stopped'
  | 'failed'

export function instanceCondition(i: StatusInput): DevboxInstanceCondition {
  switch (i.status) {
    case DevboxInstanceStatus.Provisioning:
      return i.statusReason === RESUMING_REASON ? 'resuming' : 'starting'
    case DevboxInstanceStatus.Pending:
      return 'starting'
    case DevboxInstanceStatus.Snapshotting:
      return 'snapshotting'
    case DevboxInstanceStatus.Suspended:
      return 'suspended'
    case DevboxInstanceStatus.Completed:
      return 'completed'
    case DevboxInstanceStatus.Cancelled:
      return 'stopped'
    case DevboxInstanceStatus.Failed:
      return 'failed'
    default:
      return i.foregroundState === DevboxForegroundState.RequiresAction
        ? 'needsYou'
        : 'running'
  }
}

export const CONDITION_LABEL: Record<DevboxInstanceCondition, string> = {
  needsYou: 'needs you',
  running: 'running',
  starting: 'starting',
  resuming: 'resuming',
  snapshotting: 'snapshotting',
  suspended: 'suspended',
  completed: 'completed',
  stopped: 'stopped',
  failed: 'failed',
}

// in-flight conditions spin instead of showing an icon
const SPINNING = new Set<DevboxInstanceCondition>([
  'starting',
  'resuming',
  'snapshotting',
])

const ICONS: Partial<
  Record<
    DevboxInstanceCondition,
    ComponentType<{ size?: number; color?: string }>
  >
> = {
  needsYou: WarningIcon,
  running: PlayIcon,
  suspended: MoonIcon,
  completed: CheckOutlineIcon,
  stopped: StopIcon,
  failed: ErrorIcon,
}

export function conditionColor(
  theme: DefaultTheme,
  condition: DevboxInstanceCondition
) {
  switch (condition) {
    case 'needsYou':
      return theme.colors['icon-warning']
    case 'running':
    case 'snapshotting':
      return theme.colors['icon-success']
    case 'starting':
    case 'resuming':
      return theme.colors['icon-info']
    case 'failed':
      return theme.colors['icon-danger']
    default:
      return theme.colors['icon-xlight']
  }
}

export function DevboxInstanceStatusIcon({
  instance,
  size = 12,
}: {
  instance: StatusInput
  size?: number
}) {
  const theme = useTheme()
  const condition = instanceCondition(instance)
  const color = conditionColor(theme, condition)
  const Icon = ICONS[condition]

  return (
    <Tooltip
      label={CONDITION_LABEL[condition]}
      placement="top"
    >
      <IconWrapSC
        aria-label={CONDITION_LABEL[condition]}
        $size={size}
      >
        {SPINNING.has(condition) || !Icon ? (
          <Spinner
            size={size - 2}
            color={color}
          />
        ) : (
          <Icon
            size={size}
            color={color}
          />
        )}
      </IconWrapSC>
    </Tooltip>
  )
}

const IconWrapSC = styled.span<{ $size: number }>(({ $size }) => ({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  width: $size,
  height: $size,
}))
