import {
  Button,
  Card,
  CheckRoundedIcon,
  FolderIcon,
} from '@pluralsh/design-system'
import {
  Body1BoldP,
  Body2BoldP,
  CaptionP,
} from 'components/utils/typography/Text'
import { ReactNode, useEffect, useRef, useState } from 'react'
import styled, { css, DefaultTheme, keyframes } from 'styled-components'
import {
  CRUMBS,
  DevboxLaunchStage,
  PIGEON_START,
  PigeonPose,
  pigeonDistance,
  stepPigeon,
  useLaunchProgress,
} from './devboxLaunch'

const PIGEON_SIZE = 36
// the ground the pigeon walks: its width less its own body and a little room
const TRACK = `(100% - ${PIGEON_SIZE + 8}px)`
const along = (x: number) => `calc(${TRACK} * ${x.toFixed(4)})`

// shown above the composer while an instance boots and sets up its
// repositories. The onboarding pigeon walking the ground line is the progress
// indicator: it stops to peck a crumb as each stage finishes. A prompt sent
// meanwhile waits here and starts the first session once the box is ready.
// Once ready, the card stays until the first session starts, pointing at the
// composer below.
export function DevboxLaunching({
  name,
  stage,
  ready = false,
  readyHint,
  action,
  queued,
  queuedLabel = 'Starts when ready',
  onCancelQueued,
}: {
  name: string
  stage: DevboxLaunchStage
  ready?: boolean
  readyHint?: string
  action?: ReactNode
  queued?: Nullable<string>
  queuedLabel?: string
  onCancelQueued?: () => void
}) {
  const progress = useLaunchProgress(stage)
  const { walkerRef, trailRef, pose, eaten } = usePigeonWalk(
    pigeonDistance(progress)
  )

  return (
    <Card css={{ overflow: 'hidden' }}>
      {ready ? (
        <CelebrateSC aria-hidden>
          <CelebrateStageSC>
            {SPARKS.map((spark, i) => (
              <SparkSC
                key={i}
                style={{
                  left: spark.left,
                  top: spark.top,
                  background: spark.color,
                  animationDelay: `${i * 0.3}s`,
                }}
              />
            ))}
            <ShadowSC />
            <HappySC>
              <Pigeon />
            </HappySC>
          </CelebrateStageSC>
        </CelebrateSC>
      ) : (
        <StageSC>
          <GroundSC aria-hidden>
            <TrailSC ref={trailRef} />
            {CRUMBS.map((crumb, i) => (
              <CrumbSC
                key={crumb}
                style={{
                  left: `calc(${along(crumb)} + ${PIGEON_SIZE + 5}px)`,
                  opacity: i < eaten ? 0 : 1,
                }}
              />
            ))}
            <WalkerSC
              ref={walkerRef}
              $pose={pose}
            >
              <Pigeon />
            </WalkerSC>
          </GroundSC>
        </StageSC>
      )}
      {action ? (
        <SetupSC>
          {ready ? (
            <CheckRoundedIcon
              size={16}
              color="icon-success"
            />
          ) : (
            <FolderIcon size={16} />
          )}
          <div>
            <Body2BoldP as="h1">
              {ready ? `${name} is ready` : `Launching ${name}`}
            </Body2BoldP>
            <CaptionP
              role="status"
              title={ready ? undefined : stage.hint}
              $color="text-light"
            >
              {ready ? 'Workspace setup complete' : stage.label}
            </CaptionP>
          </div>
        </SetupSC>
      ) : (
        <FooterSC>
          {ready && (
            <CheckRoundedIcon
              size={16}
              color="icon-success"
            />
          )}
          <Body1BoldP as="h1">
            {ready ? `${name} is ready` : `Launching ${name}`}
          </Body1BoldP>
          <SpacerSC />
          <StatusSC
            role="status"
            $color="text-xlight"
          >
            {ready ? readyHint : stage.label}
          </StatusSC>
          {!ready && stage.hint && (
            <HintSC $color="text-xlight">{stage.hint}</HintSC>
          )}
        </FooterSC>
      )}
      {action}
      {queued && (
        <FooterSC>
          <CaptionP $color="text-xlight">{queuedLabel}</CaptionP>
          <QueuedSC $color="text-light">{queued}</QueuedSC>
          {onCancelQueued && (
            <Button
              small
              tertiary
              onClick={onCancelQueued}
            >
              Cancel
            </Button>
          )}
        </FooterSC>
      )}
    </Card>
  )
}

// moves the pigeon frame by frame at its own pace, writing its position to the
// element directly; only pose changes and eaten crumbs re-render
function usePigeonWalk(goal: number) {
  const walkerRef = useRef<HTMLDivElement>(null)
  const trailRef = useRef<HTMLSpanElement>(null)
  const goalRef = useRef(goal)
  const [pose, setPose] = useState<PigeonPose>('idle')
  const [eaten, setEaten] = useState(0)

  useEffect(() => {
    goalRef.current = goal
  })

  useEffect(() => {
    const instant = window.matchMedia(
      '(prefers-reduced-motion: reduce)'
    ).matches
    let walk = PIGEON_START
    let last = performance.now()
    let frame = 0
    const tick = (now: number) => {
      const dt = Math.min(0.1, (now - last) / 1000)
      last = now
      walk = stepPigeon(walk, goalRef.current, now, dt, instant)
      setPose(walk.pose)
      setEaten(walk.eaten)
      if (walkerRef.current) walkerRef.current.style.left = along(walk.x)
      if (trailRef.current)
        trailRef.current.style.width = `calc(${along(walk.x)} + 18px)`
      frame = requestAnimationFrame(tick)
    }
    frame = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(frame)
  }, [])

  return { walkerRef, trailRef, pose, eaten }
}

// the pixel pigeon from the CLI's guided setup, 18×18 cells drawn at 2×
function Pigeon() {
  return (
    <PigeonSvgSC
      width={PIGEON_SIZE}
      height={PIGEON_SIZE}
      viewBox="0 0 18 18"
      shapeRendering="crispEdges"
      aria-hidden
    >
      {BODY.map(([x, y, w, h, fill], i) => (
        <rect
          key={i}
          x={x}
          y={y}
          width={w}
          height={h}
          fill={fill}
        />
      ))}
      <g className="pigeon-head">
        {HEAD.map(([x, y, w, h, fill], i) => (
          <rect
            key={i}
            x={x}
            y={y}
            width={w}
            height={h}
            fill={fill}
          />
        ))}
      </g>
    </PigeonSvgSC>
  )
}

type Cell = [number, number, number, number, string]

const BODY: Cell[] = [
  [1, 11, 3, 1, '#383D47'],
  [0, 12, 4, 1, '#2A2E37'],
  [1, 13, 3, 1, '#383D47'],
  [9, 7, 7, 1, '#2C7A86'],
  [8, 8, 8, 1, '#7B6FD6'],
  [3, 9, 13, 5, '#C5C9D2'],
  [12, 9, 4, 5, '#E3E4E7'],
  [5, 14, 9, 1, '#C5C9D2'],
  [5, 9, 7, 4, '#A1A5B0'],
  [6, 10, 5, 1, '#5D626F'],
  [7, 12, 4, 1, '#4C505C'],
  [7, 15, 1, 2, '#E8A33D'],
  [11, 15, 1, 2, '#E8A33D'],
  [6, 17, 3, 1, '#E8A33D'],
  [10, 17, 3, 1, '#E8A33D'],
]

const HEAD: Cell[] = [
  [11, 3, 5, 4, '#E3E4E7'],
  [13, 4, 2, 2, '#E8A33D'],
  [14, 4, 1, 1, '#171A21'],
  [16, 5, 2, 1, '#A1A5B0'],
  [16, 4, 1, 1, '#EEF0F1'],
  [10, 0, 6, 2, '#8B7FE0'],
  [9, 2, 9, 1, '#7B6FD6'],
  [11, 1, 1, 1, '#EEF0F1'],
  [12, 1, 3, 1, '#C5C9D2'],
]

const CRUMB = '#F5C28D'

const SPARKS = [
  { left: 22, top: 8, color: CRUMB },
  { left: 92, top: 4, color: '#8B7FE0' },
  { left: 12, top: 30, color: '#17E8A0' },
  { left: 102, top: 28, color: CRUMB },
]

// pixel art moves a whole cell at a time, so poses step rather than glide.
// Walking: the body rises on each step and the head bobs forward and back,
// the way a pigeon's does.
const stepBob = keyframes`
  0%, 100% { transform: translateY(0); }
  50% { transform: translateY(-2px); }
`
const headBob = keyframes`
  0%, 100% { transform: translateX(0); }
  50% { transform: translateX(1px); }
`
// pecking: a slight lean from the feet while the head dips to the ground
const lean = keyframes`
  0%, 15%, 85%, 100% { transform: rotate(0); }
  35%, 65% { transform: rotate(10deg); }
`
const dip = keyframes`
  0%, 15%, 85%, 100% { transform: translate(0, 0); }
  35%, 65% { transform: translate(1px, 2px); }
`
// standing about: the odd look down
const glance = keyframes`
  0%, 80%, 100% { transform: translate(0, 0); }
  85%, 95% { transform: translate(1px, 1px); }
`
// ready: a bouncy celebration with a squashing shadow and sparkles
const joy = keyframes`
  0%, 55%, 100% { transform: translateY(0); }
  15% { transform: translateY(-12px); }
  30% { transform: translateY(0); }
  42% { transform: translateY(-6px); }
`
const shadow = keyframes`
  0%, 55%, 100% { transform: scaleX(1); opacity: .5; }
  15% { transform: scaleX(.5); opacity: .2; }
  30% { transform: scaleX(1); opacity: .5; }
  42% { transform: scaleX(.7); opacity: .3; }
`
const sparkle = keyframes`
  0%, 100% { opacity: 0; transform: scale(.5); }
  40%, 60% { opacity: 1; transform: scale(1); }
`
const reducedMotion = '@media (prefers-reduced-motion: reduce)'

// the pigeon is drawn for a dark ground, so light mode keeps the stage dark
const stageBackground = (theme: DefaultTheme) =>
  theme.mode === 'light' ? theme.colors.grey[900] : undefined

const PigeonSvgSC = styled.svg({ display: 'block', overflow: 'visible' })

const StageSC = styled.div(({ theme }) => ({
  padding: `${theme.spacing.xxlarge} ${theme.spacing.xlarge} ${theme.spacing.xlarge}`,
  background: stageBackground(theme),
}))

const GroundSC = styled.div(({ theme }) => ({
  position: 'relative',
  height: PIGEON_SIZE,
  borderBottom: `1px solid ${theme.mode === 'light' ? theme.colors.grey[700] : theme.colors['border-input']}`,
}))

const TrailSC = styled.span(({ theme }) => ({
  position: 'absolute',
  bottom: -1,
  left: 0,
  height: 1,
  background: theme.colors['text-xlight'],
}))

const CrumbSC = styled.span({
  position: 'absolute',
  bottom: 0,
  width: 3,
  height: 3,
  background: CRUMB,
  transition: 'opacity 0.4s ease-out',
})

const WalkerSC = styled.div<{ $pose: PigeonPose }>`
  position: absolute;
  bottom: 0;
  left: 0;
  width: ${PIGEON_SIZE}px;
  height: ${PIGEON_SIZE}px;

  svg {
    transform-origin: 55% 100%;
  }

  ${({ $pose }) =>
    $pose === 'walk'
      ? css`
          svg {
            animation: ${stepBob} 0.42s steps(1, end) infinite;
          }
          .pigeon-head {
            animation: ${headBob} 0.42s steps(1, end) infinite;
          }
        `
      : $pose === 'peck'
        ? css`
            svg {
              animation: ${lean} 0.75s ease-in-out infinite;
            }
            .pigeon-head {
              animation: ${dip} 0.75s ease-in-out infinite;
            }
          `
        : css`
              .pigeon-head {
                animation: ${glance} 4s steps(1, end) infinite;
              }
            `}

  ${reducedMotion} {
    svg,
    .pigeon-head {
      animation: none;
    }
  }
`

const FooterSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: `${theme.spacing.small} ${theme.spacing.medium}`,
  borderTop: theme.borders['fill-one'],
  // nothing is cut off: when the line runs out of room, what follows wraps
  flexWrap: 'wrap',
  rowGap: theme.spacing.xxsmall,
}))

const SpacerSC = styled.span({ flex: 1 })

const SetupSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: theme.spacing.medium,
  borderTop: theme.borders['fill-one'],
  overflowWrap: 'anywhere',
  '& > svg': { flexShrink: 0 },
}))

const StatusSC = CaptionP

// what the current step is for, on its own line under the title
const HintSC = styled(CaptionP)({ flexBasis: '100%' })

const QueuedSC = styled(CaptionP)({
  flex: '1 1 240px',
  minWidth: 0,
  overflowWrap: 'anywhere',
})

const CelebrateSC = styled.div(({ theme }) => ({
  display: 'flex',
  justifyContent: 'center',
  padding: `${theme.spacing.xlarge} ${theme.spacing.large} ${theme.spacing.medium}`,
  background: stageBackground(theme),
}))

const CelebrateStageSC = styled.div({
  position: 'relative',
  width: 120,
  height: 64,
})

const SparkSC = styled.span`
  position: absolute;
  width: 4px;
  height: 4px;
  animation: ${sparkle} 1.6s steps(3, end) infinite;

  ${reducedMotion} {
    animation: none;
    opacity: 1;
  }
`

const ShadowSC = styled.span`
  position: absolute;
  left: 46px;
  bottom: 0;
  width: 28px;
  height: 2px;
  background: rgba(0, 0, 0, 0.45);
  animation: ${shadow} 1.6s ease-out infinite;

  ${reducedMotion} {
    animation: none;
  }
`

const HappySC = styled.div`
  position: absolute;
  left: 42px;
  bottom: 2px;
  width: ${PIGEON_SIZE}px;
  height: ${PIGEON_SIZE}px;
  animation: ${joy} 1.6s ease-out infinite;

  ${reducedMotion} {
    animation: none;
  }
`
