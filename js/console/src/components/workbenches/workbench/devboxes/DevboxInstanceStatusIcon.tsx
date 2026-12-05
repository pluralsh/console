import { Spinner, Tooltip } from '@pluralsh/design-system'
import {
  DevboxForegroundState,
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'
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
  needsYou: 'Needs you',
  running: 'Running',
  starting: 'Starting',
  resuming: 'Resuming',
  snapshotting: 'Snapshotting',
  suspended: 'Suspended',
  completed: 'Completed',
  stopped: 'Stopped',
  failed: 'Failed',
}

// Linear-style: a soft halo (a dashed ring when suspended) with a pie filled
// in to show how far along the box is toward running, its color saying what
// kind of state it's in. Waking states show the standard spinner instead.
const GLYPH: Record<
  DevboxInstanceCondition,
  { fill: number; spin?: boolean; dashed?: boolean }
> = {
  // asleep: a dashed ring, resumable
  suspended: { fill: 0, dashed: true },
  starting: { fill: 0.25, spin: true },
  resuming: { fill: 0.25, spin: true },
  snapshotting: { fill: 0.5 },
  needsYou: { fill: 0.75 },
  running: { fill: 1 },
  failed: { fill: 1 },
  // ended, whether stopped by someone or completed after sitting suspended past
  // its box's completeAfter: the same filled grey, told apart by the tooltip
  completed: { fill: 1 },
  stopped: { fill: 1 },
}

export function conditionColor(
  theme: DefaultTheme,
  condition: DevboxInstanceCondition
) {
  switch (condition) {
    case 'needsYou':
      return theme.colors['icon-warning']
    case 'running':
      return theme.colors['icon-success']
    case 'starting':
    case 'resuming':
    case 'snapshotting':
      return theme.colors['icon-info']
    case 'failed':
      return theme.colors['icon-danger']
    case 'completed':
    case 'stopped':
      return theme.colors['icon-light']
    default:
      return theme.colors['icon-xlight']
  }
}

const VIEWBOX = 14
const CENTER = VIEWBOX / 2
const RING = 6 // ring radius, drawn with a 1.5 stroke
const PIE = 4 // the fill's radius, leaving a hairline gap inside the ring
// every state but suspended sits on a soft disc of its own color in place of a
// stroked ring, so the pie reads as progress over a track
const HALO = 7
const HALO_OPACITY = 0.2

// the wedge from 12 o'clock clockwise through `fill` of a turn
function wedge(fill: number) {
  const angle = fill * 2 * Math.PI
  const x = CENTER + PIE * Math.sin(angle)
  const y = CENTER - PIE * Math.cos(angle)
  return `M ${CENTER} ${CENTER} L ${CENTER} ${CENTER - PIE} A ${PIE} ${PIE} 0 ${fill > 0.5 ? 1 : 0} 1 ${x} ${y} Z`
}

export function DevboxInstanceStatusIcon({
  instance,
  resuming = false,
  size = 14,
}: {
  instance: StatusInput
  // a resume asked for that the server hasn't reported yet
  resuming?: boolean
  size?: number
}) {
  const theme = useTheme()
  const condition =
    resuming && instance.status === DevboxInstanceStatus.Suspended
      ? 'resuming'
      : instanceCondition(instance)
  const color = conditionColor(theme, condition)
  const { fill, spin, dashed } = GLYPH[condition]
  const label = CONDITION_LABEL[condition]

  if (spin)
    return (
      <Tooltip
        label={label}
        placement="top"
      >
        <SpinnerFrameSC
          role="img"
          aria-label={label}
          data-condition={condition}
          $size={size}
        >
          <Spinner
            color={color}
            size={size - 2}
          />
        </SpinnerFrameSC>
      </Tooltip>
    )

  return (
    <Tooltip
      label={label}
      placement="top"
    >
      <SvgSC
        role="img"
        aria-label={label}
        data-condition={condition}
        width={size}
        height={size}
        viewBox={`0 0 ${VIEWBOX} ${VIEWBOX}`}
        fill="none"
      >
        {dashed ? (
          <circle
            cx={CENTER}
            cy={CENTER}
            r={RING}
            stroke={color}
            strokeWidth={1.5}
            strokeDasharray="1.4 1.6"
          />
        ) : (
          <circle
            cx={CENTER}
            cy={CENTER}
            r={HALO}
            fill={color}
            fillOpacity={HALO_OPACITY}
          />
        )}
        {fill >= 1 ? (
          <circle
            cx={CENTER}
            cy={CENTER}
            r={PIE}
            fill={color}
          />
        ) : fill > 0 ? (
          <path
            d={wedge(fill)}
            fill={color}
          />
        ) : null}
      </SvgSC>
    </Tooltip>
  )
}

const SvgSC = styled.svg({ display: 'block', flexShrink: 0 })

// keeps the spinner on the same footprint as the glyphs so rows don't shift
const SpinnerFrameSC = styled.span<{ $size: number }>(({ $size }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  width: $size,
  height: $size,
}))
