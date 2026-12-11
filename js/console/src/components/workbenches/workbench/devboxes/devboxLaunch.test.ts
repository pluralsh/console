import { DevboxInstanceStatus } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  CRUMBS,
  LAUNCH_HOLD,
  LAUNCH_STOPS,
  launchStage,
  PIGEON_START,
  PigeonWalk,
  pigeonDistance,
  stepPigeon,
} from './devboxLaunch'

describe('launchStage', () => {
  it('follows the instance from scheduling to worktrees', () => {
    expect(launchStage(DevboxInstanceStatus.Pending, null).label).toBe(
      'Scheduling the instance'
    )
    expect(launchStage(DevboxInstanceStatus.Provisioning, null).label).toBe(
      'Booting the devbox'
    )
    const cloning = launchStage(DevboxInstanceStatus.Running, {
      step: 'cloning',
      done: 2,
      total: 4,
    })
    expect(cloning.label).toBe('Cloning repositories · 2 of 4')
    expect(cloning.frac).toBe(0.5)
    expect(
      launchStage(DevboxInstanceStatus.Running, {
        step: 'worktrees',
        done: 0,
        total: 0,
      }).label
    ).toBe('Preparing worktrees')
  })

  it('counts and explains the setup steps', () => {
    const worktrees = launchStage(DevboxInstanceStatus.Running, {
      step: 'worktrees',
      done: 1,
      total: 3,
    })
    expect(worktrees.label).toBe('Preparing worktrees · 1 of 3')
    expect(worktrees.hint).toMatch(/worktrees/)
    const reading = launchStage(DevboxInstanceStatus.Running, {
      step: 'reading',
      done: 2,
      total: 5,
    })
    expect(reading.label).toBe('Reading repositories · 2 of 5')
    expect(reading.hint).toBeTruthy()
    expect(
      launchStage(DevboxInstanceStatus.Provisioning, null).hint
    ).toBeUndefined()
  })
})

describe('pigeonDistance', () => {
  it('runs from 0 to 1 and stands still while pecking', () => {
    expect(pigeonDistance(0)).toBe(0)
    expect(pigeonDistance(1)).toBe(1)
    const stop = LAUNCH_STOPS[1]
    expect(pigeonDistance(stop + LAUNCH_HOLD / 2)).toBeCloseTo(
      pigeonDistance(stop)
    )
  })
})

describe('stepPigeon', () => {
  const walkFor = (walk: PigeonWalk, goal: number, secs: number, t0 = 0) => {
    let now = t0
    for (let i = 0; i < secs * 60; i++) {
      now += 1000 / 60
      walk = stepPigeon(walk, goal, now, 1 / 60)
    }
    return { walk, now }
  }

  it('walks at its own pace instead of jumping to the goal', () => {
    const { walk } = walkFor(PIGEON_START, CRUMBS[0], 0.5)
    expect(walk.x).toBeGreaterThan(0)
    expect(walk.x).toBeLessThan(CRUMBS[0])
    expect(walk.pose).toBe('walk')
  })

  it('stops at a passed crumb, pecks it, then eats it', () => {
    let { walk, now } = walkFor(PIGEON_START, 0.5, 1.5)
    expect(walk.x).toBeCloseTo(CRUMBS[0])
    expect(walk.pose).toBe('peck')
    ;({ walk, now } = walkFor(walk, 0.5, 2, now))
    expect(walk.eaten).toBe(1)
    expect(walk.x).toBeGreaterThan(CRUMBS[0])
  })

  it('ignores small creeps of progress', () => {
    const walk = stepPigeon(PIGEON_START, 0.005, 16, 1 / 60)
    expect(walk.pose).toBe('idle')
    expect(walk.x).toBe(0)
  })
})
