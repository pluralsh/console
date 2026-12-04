import { Tooltip } from '@pluralsh/design-system'
import {
  DevboxForegroundState,
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'
import { useId } from 'react'
import styled, {
  css,
  DefaultTheme,
  keyframes,
  useTheme,
} from 'styled-components'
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

// Linear-style: a ring with a pie filled in to show how far along the box is
// toward running, its color saying what kind of state it's in. Waking states
// spin their wedge.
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

// Squared like the workbench's buttons: a rounded-square outline with a
// rounded square inside it, filled as far as the pie would be (a wedge clipped
// to the inner square).
const VIEWBOX = 14
const CENTER = VIEWBOX / 2
const STROKE = 1.5
// the outline, inset half its stroke so it isn't clipped
const OUTER = STROKE / 2
const OUTER_SIZE = VIEWBOX - STROKE
// the fill, leaving a hairline gap inside the outline
const INNER = 3.5
const INNER_SIZE = VIEWBOX - 2 * INNER
// past the inner square's corners, so a wedge covers them
const WEDGE = 6

// the wedge from 12 o'clock clockwise through `fill` of a turn
function wedge(fill: number) {
  const angle = fill * 2 * Math.PI
  const x = CENTER + WEDGE * Math.sin(angle)
  const y = CENTER - WEDGE * Math.cos(angle)
  return `M ${CENTER} ${CENTER} L ${CENTER} ${CENTER - WEDGE} A ${WEDGE} ${WEDGE} 0 ${fill > 0.5 ? 1 : 0} 1 ${x} ${y} Z`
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
  // react's ids carry characters url(#…) references choke on
  const clipId = `devbox-status-${useId().replace(/[^\w-]/g, '')}`
  // the buttons' radius, in the icon's own units; the fill's scaled to match
  const outerRadius = (theme.borderRadiuses.medium * VIEWBOX) / size
  const innerRadius = outerRadius * (INNER_SIZE / OUTER_SIZE)
  const label = CONDITION_LABEL[condition]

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
        <defs>
          <clipPath id={clipId}>
            <rect
              x={INNER}
              y={INNER}
              width={INNER_SIZE}
              height={INNER_SIZE}
              rx={innerRadius}
            />
          </clipPath>
        </defs>
        <rect
          x={OUTER}
          y={OUTER}
          width={OUTER_SIZE}
          height={OUTER_SIZE}
          rx={outerRadius}
          stroke={color}
          strokeWidth={STROKE}
          strokeDasharray={dashed ? '1.4 1.6' : undefined}
        />
        {fill >= 1 ? (
          <rect
            x={INNER}
            y={INNER}
            width={INNER_SIZE}
            height={INNER_SIZE}
            rx={innerRadius}
            fill={color}
          />
        ) : fill > 0 ? (
          <g clipPath={`url(#${clipId})`}>
            <WedgeSC
              d={wedge(fill)}
              fill={color}
              $spin={!!spin}
            />
          </g>
        ) : null}
      </SvgSC>
    </Tooltip>
  )
}

const rotate = keyframes`
  from { transform: rotate(0deg); }
  to { transform: rotate(360deg); }
`

const SvgSC = styled.svg({ display: 'block', flexShrink: 0 })

const spinning = css`
  animation: ${rotate} 1s linear infinite;
  @media (prefers-reduced-motion: reduce) {
    animation: none;
  }
`

const WedgeSC = styled.path<{ $spin: boolean }>`
  transform-origin: ${CENTER}px ${CENTER}px;
  transform-box: view-box;
  ${({ $spin }) => $spin && spinning}
`
