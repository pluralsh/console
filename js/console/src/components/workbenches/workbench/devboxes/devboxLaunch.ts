import { DevboxInstanceStatus } from 'generated/graphql'
import { useEffect, useState } from 'react'
import { DevboxHydrationProgress } from './devboxIdle'

export type DevboxLaunchStage = {
  label: string
  start: number
  end: number
  // real progress within the stage, when the box reports one
  frac?: number
  // what the stage is for, for the setup steps a person might not expect
  hint?: string
}

const STAGES = {
  scheduling: { label: 'Scheduling the instance', start: 0, end: 0.12 },
  booting: { label: 'Booting the devbox', start: 0.12, end: 0.4 },
  cloning: { label: 'Cloning repositories', start: 0.4, end: 0.9 },
  worktrees: { label: 'Preparing worktrees', start: 0.9, end: 1 },
} as const

// where the pigeon stops to peck: the end of every stage but the last
export const LAUNCH_STOPS = [
  STAGES.scheduling.end,
  STAGES.booting.end,
  STAGES.cloning.end,
]
// the share of progress the pigeon spends pecking at each stop
export const LAUNCH_HOLD = 0.04

// the stage a starting instance is in, from its status and repository setup
const HINTS = {
  cloning:
    "Copying your repositories onto the devbox. Sessions can start once they're in place.",
  reading: "Checking each cloned repository's branches and changes.",
  worktrees:
    'Each session works in its own worktrees. These let your first one start right away.',
}

export function launchStage(
  status: DevboxInstanceStatus,
  hydrating: Nullable<DevboxHydrationProgress>
): DevboxLaunchStage {
  if (status === DevboxInstanceStatus.Pending) return STAGES.scheduling
  if (!hydrating) return STAGES.booting
  const { step, done, total } = hydrating
  // "· 2 of 5", when the box counts the step
  const count = total > 0 ? ` · ${Math.min(done, total)} of ${total}` : ''
  const frac = total > 0 ? Math.min(done, total) / total : undefined
  if (step === 'worktrees')
    return {
      ...STAGES.worktrees,
      label: `${STAGES.worktrees.label}${count}`,
      frac,
      hint: HINTS.worktrees,
    }
  // reading follows cloning in the same stretch of the walk
  return {
    ...STAGES.cloning,
    label: `${step === 'reading' ? 'Reading repositories' : STAGES.cloning.label}${count}`,
    frac,
    hint: HINTS[step],
  }
}

// how far along the ground the pigeon is at progress p, standing still while
// it pecks at each stop
export function pigeonDistance(p: number) {
  const held = LAUNCH_STOPS.reduce(
    (sum, stop) => sum + Math.max(0, Math.min(p - stop, LAUNCH_HOLD)),
    0
  )
  return clamp((p - held) / (1 - LAUNCH_STOPS.length * LAUNCH_HOLD))
}

// where each crumb lies along the ground, in the pigeon's distance units
export const CRUMBS = LAUNCH_STOPS.map(pigeonDistance)

export type PigeonPose = 'walk' | 'peck' | 'idle'
export type PigeonWalk = {
  x: number
  // crumbs eaten so far, in order
  eaten: number
  walking: boolean
  // when the current peck ends, in ms; 0 when not pecking
  peckUntil: number
  pose: PigeonPose
}

export const PIGEON_START: PigeonWalk = {
  x: 0,
  eaten: 0,
  walking: false,
  peckUntil: 0,
  pose: 'idle',
}

// a stroll: the share of the ground covered per second
const WALK_SPEED = 0.07
// further behind its goal than this, the pigeon picks up the pace
const CATCH_UP = 0.2
// small creeps of progress don't set it off: it waits for a step's worth
const START_GAP = 0.02
const PECK_MS = 1_500

// the pigeon walks at its own pace toward where progress says it should be,
// stops at each crumb progress has passed, pecks it, then goes on; it never
// runs to keep up with a jump in progress
export function stepPigeon(
  walk: PigeonWalk,
  goal: number,
  now: number,
  dt: number,
  instant = false
): PigeonWalk {
  if (walk.peckUntil) {
    if (now < walk.peckUntil) return { ...walk, pose: 'peck' }
    walk = { ...walk, peckUntil: 0, eaten: walk.eaten + 1 }
  }
  const crumb = CRUMBS[walk.eaten]
  const toCrumb = crumb !== undefined && goal >= crumb
  const stopAt = toCrumb ? crumb : Math.max(walk.x, goal)
  const gap = stopAt - walk.x
  const walking = walk.walking
    ? gap > 0.0005
    : gap > START_GAP || (toCrumb && gap > 0.0005)

  let x = walk.x
  if (instant) x = stopAt
  else if (walking) {
    const speed = WALK_SPEED * (goal - walk.x > CATCH_UP ? 1.8 : 1)
    x = Math.min(stopAt, x + speed * dt)
  }

  if (toCrumb && stopAt - x <= 0.0005)
    return {
      x: stopAt,
      eaten: walk.eaten,
      walking: false,
      peckUntil: now + (instant ? 0 : PECK_MS),
      pose: instant ? 'idle' : 'peck',
    }
  return {
    x,
    eaten: walk.eaten,
    walking: walking && stopAt - x > 0.0005,
    peckUntil: 0,
    pose: walking ? 'walk' : 'idle',
  }
}

const TICK = 250
const STAGE_EASE = 8_000

// progress that never goes back and keeps creeping inside a stage, so a box
// that sits in one status for a while still looks alive; it only crosses into
// the next stage once the instance gets there
export function useLaunchProgress({ start, end, frac }: DevboxLaunchStage) {
  const [progress, setProgress] = useState(start)

  useEffect(() => {
    const enteredAt = Date.now()
    const timer = setInterval(() => {
      const within =
        frac !== undefined
          ? clamp(frac) * 0.95
          : 0.9 * (1 - Math.exp(-(Date.now() - enteredAt) / STAGE_EASE))
      const goal = start + (end - start) * within
      setProgress((prev) =>
        prev >= goal ? prev : Math.max(start, prev + (goal - prev) * 0.3)
      )
    }, TICK)
    return () => clearInterval(timer)
  }, [start, end, frac])

  return Math.max(progress, start)
}

function clamp(n: number) {
  return Math.max(0, Math.min(1, n))
}
