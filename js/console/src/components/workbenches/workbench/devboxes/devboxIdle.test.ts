import { DevboxInstanceStatus } from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import {
  busyReasonLabel,
  getDevboxAwakeStatus,
  hydrationProgress,
  threadCommands,
} from './devboxIdle'

const now = new Date('2026-11-20T12:00:00Z')
const at = (seconds: number) =>
  new Date(now.getTime() + seconds * 1000).toISOString()

describe('busyReasonLabel', () => {
  it("names an agent's command apart from a terminal job", () => {
    expect(
      busyReasonLabel({ kind: 'TERMINAL_JOB', thread_id: 't1', detail: 'x' })
    ).toBe('agent command running')
    expect(
      busyReasonLabel({ kind: 'TERMINAL_JOB', terminal_id: 'pty-1' })
    ).toBe('terminal job running')
  })
})

describe('hydrationProgress', () => {
  const hydrating = (detail: string) => ({
    kind: 'process_activity',
    terminal_id: 'workspace-hydration',
    detail,
  })

  it('reads a first boot clone progress', () => {
    const cloning = hydrating('cloning repositories 3/12')
    expect(hydrationProgress({ busyReasons: [cloning] })).toEqual({
      step: 'cloning',
      done: 3,
      total: 12,
    })
    expect(busyReasonLabel(cloning)).toBe('cloning repositories')
  })

  it('reads the repositories being read after cloning', () => {
    const reading = hydrating('reading repositories 7/23')
    expect(hydrationProgress({ busyReasons: [reading] })).toEqual({
      step: 'reading',
      done: 7,
      total: 23,
    })
    expect(busyReasonLabel(reading)).toBe('reading repositories')
  })

  it('reads the worktrees prepared after cloning', () => {
    const preparing = hydrating('preparing worktrees 5/23')
    expect(hydrationProgress({ busyReasons: [preparing] })).toEqual({
      step: 'worktrees',
      done: 5,
      total: 23,
    })
    expect(busyReasonLabel(preparing)).toBe('preparing worktrees')
  })

  it('is null once hydration is over', () => {
    expect(
      hydrationProgress({ busyReasons: [{ kind: 'process_activity' }] })
    ).toBeNull()
    expect(hydrationProgress(null)).toBeNull()
  })
})

describe('threadCommands', () => {
  it("lists only this thread's agent commands", () => {
    const idleState = {
      busyReasons: [
        {
          kind: 'terminal_job',
          thread_id: 't1',
          terminal_id: 'bg-1',
          tool_call_id: 'tc-1',
          detail: 'npm run build',
        },
        {
          kind: 'terminal_job',
          thread_id: 't2',
          terminal_id: 'bg-2',
          detail: 'go test',
        },
        { kind: 'terminal_job', terminal_id: 'pty-1' },
        { kind: 'agent_turn', thread_id: 't1' },
        { kind: 'TERMINAL_JOB', thread_id: 't1', terminal_id: 'bg-3' },
      ],
    }
    expect(threadCommands(idleState, 't1')).toEqual([
      // the tool call that started it, where the click through finds its output
      { id: 'bg-1', label: 'npm run build', toolCallId: 'tc-1' },
      { id: 'bg-3', label: 'background command' },
    ])
    expect(threadCommands(null, 't1')).toEqual([])
  })
})

describe('getDevboxAwakeStatus', () => {
  it('warns when an idle instance suspends within a minute', () => {
    const status = getDevboxAwakeStatus(
      {
        status: DevboxInstanceStatus.Running,
        idleState: { idle: true, suspendsAt: at(30) },
      },
      { now }
    )
    expect(status.tone).toBe('warning')
    expect(status.label).toBe('Idle · suspends in 30s')
  })

  it('ignores a deadline left over from before the instance was woken', () => {
    const status = getDevboxAwakeStatus(
      {
        status: DevboxInstanceStatus.Running,
        idleState: { idle: true, suspendsAt: at(-10 * 60) },
      },
      { now }
    )
    expect(status.label).toBe('Awake')
  })

  it('ignores a just-passed deadline from the run before this one', () => {
    const status = getDevboxAwakeStatus(
      {
        status: DevboxInstanceStatus.Running,
        awakeSince: at(-5),
        idleState: { idle: true, suspendsAt: at(-20) },
      },
      { now }
    )
    expect(status.label).toBe('Awake')
  })

  it('shows a suspended box the gateway is waking as resuming', () => {
    const waking = getDevboxAwakeStatus(
      { status: DevboxInstanceStatus.Provisioning, statusReason: 'resuming' },
      { now }
    )
    expect(waking.label).toBe('Resuming…')
    const fresh = getDevboxAwakeStatus(
      { status: DevboxInstanceStatus.Provisioning },
      { now }
    )
    expect(fresh.label).toBe('Starting…')
  })
})
