import dayjs from 'dayjs'
import {
  DevboxForegroundState,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'

export const DEFAULT_MAX_DEFERRAL_SECONDS = 12 * 60 * 60
export const SUSPENDING_SOON_SECONDS = 60
export const PRESENCE_HEARTBEAT_MS = 30_000

export type KeepAwakePreset = { key: string; label: string; minutes: number }

export const KEEP_AWAKE_PRESETS: KeepAwakePreset[] = [
  { key: '30m', label: '30 minutes', minutes: 30 },
  { key: '1h', label: '1 hour', minutes: 60 },
  { key: '4h', label: '4 hours', minutes: 4 * 60 },
  { key: '12h', label: '12 hours', minutes: 12 * 60 },
]

// a workbench can only lower the box's ceiling
export function effectiveMaxDeferral(
  boxMaxDeferral: Nullable<number>,
  workbenchMaxDeferral: Nullable<number>
) {
  const limits = [boxMaxDeferral, workbenchMaxDeferral].filter(
    (v): v is number => typeof v === 'number' && v > 0
  )
  return limits.length ? Math.min(...limits) : DEFAULT_MAX_DEFERRAL_SECONDS
}

export function keepAwakeUntil({
  minutes,
  from,
  maxDeferralSeconds,
  now = new Date(),
}: {
  minutes: number
  // extending starts from the current deferral rather than now
  from?: Nullable<string | Date>
  maxDeferralSeconds: number
  now?: Date
}): Date {
  const start = from && dayjs(from).isAfter(now) ? dayjs(from) : dayjs(now)
  const requested = start.add(minutes, 'minute')
  const ceiling = dayjs(now).add(maxDeferralSeconds, 'second')
  return (requested.isAfter(ceiling) ? ceiling : requested).toDate()
}

export function clampCustomKeepAwake(
  until: Date,
  maxDeferralSeconds: number,
  now: Date = new Date()
): { until: Date; error?: string; clamped: boolean } {
  if (!dayjs(until).isAfter(now))
    return { until, clamped: false, error: 'Pick a time in the future' }
  const ceiling = dayjs(now).add(maxDeferralSeconds, 'second')
  if (dayjs(until).isAfter(ceiling))
    return { until: ceiling.toDate(), clamped: true }
  return { until, clamped: false }
}

export function isKeptAwake(
  instance: Pick<DevboxInstanceTinyFragment, 'keepAwakeUntil'>,
  now: Date = new Date()
) {
  return (
    !!instance.keepAwakeUntil && dayjs(instance.keepAwakeUntil).isAfter(now)
  )
}

// devbox.v1 BusyReasonKind, without its prefix
const BUSY_REASON_LABELS: Record<string, string> = {
  agent_turn: 'agent working',
  process_activity: 'build running',
  terminal_job: 'terminal job running',
  interactive_stream: 'someone is connected',
  viewer_lease: 'someone is watching',
  deferral_lease: 'kept awake',
  pending_interaction: 'waiting on you',
}

// the daemon's workspace.HydrationReasonID: a first boot setting up until
// sessions can start, "cloning repositories <done>/<total>", "reading
// repositories <done>/<total>", then "preparing worktrees <done>/<total>"
export const HYDRATION_REASON_ID = 'workspace-hydration'

export type DevboxHydrationProgress = {
  step: 'cloning' | 'reading' | 'worktrees'
  done: number
  total: number
}

const HYDRATION_LABELS = {
  cloning: 'cloning repositories',
  reading: 'reading repositories',
  worktrees: 'preparing worktrees',
} as const

function hydrationStep(detail: string): DevboxHydrationProgress['step'] {
  if (detail.startsWith(HYDRATION_LABELS.worktrees)) return 'worktrees'
  if (detail.startsWith(HYDRATION_LABELS.reading)) return 'reading'
  return 'cloning'
}

export function hydrationProgress(
  idleState: Nullable<
    Pick<NonNullable<DevboxInstanceFragment['idleState']>, 'busyReasons'>
  >
): Nullable<DevboxHydrationProgress> {
  const reason = idleState?.busyReasons?.find(
    (r) => r?.terminal_id === HYDRATION_REASON_ID
  )
  if (!reason) return null
  const detail = `${reason.detail ?? ''}`
  const [, done, total] = /(\d+)\/(\d+)/.exec(detail) ?? []
  return {
    step: hydrationStep(detail),
    done: Number(done ?? 0),
    total: Number(total ?? 0),
  }
}

// a reason's detail can be a bare thread id, so it's only the last resort
export function busyReasonLabel(reason: Record<string, unknown>) {
  const kind = `${reason.kind ?? ''}`.toLowerCase()
  if (reason.terminal_id === HYDRATION_REASON_ID)
    return HYDRATION_LABELS[hydrationStep(`${reason.detail ?? ''}`)]
  // an agent's command, which can outlive its turn
  if (kind === 'terminal_job' && reason.thread_id)
    return 'agent command running'
  return (
    BUSY_REASON_LABELS[kind] ||
    (reason.thread_id ? BUSY_REASON_LABELS.agent_turn : '') ||
    kind.replace(/_/g, ' ') ||
    (reason.detail as string) ||
    'busy'
  )
}

// `id` is the box's terminal id for the command (or its own id for a background task), `toolCallId` the tool call
// that started it, where its output shows in the transcript, when the box knows it
export type DevboxThreadCommand = {
  id: string
  label: string
  toolCallId?: string
}

// commands a thread's agent has running, its background tasks included, as the box last reported them
export function threadCommands(
  idleState: Nullable<
    Pick<NonNullable<DevboxInstanceFragment['idleState']>, 'busyReasons'>
  >,
  threadId: string
): DevboxThreadCommand[] {
  return (idleState?.busyReasons ?? [])
    .filter(
      (r): r is Record<string, unknown> =>
        !!r &&
        `${r.kind ?? ''}`.toLowerCase() === 'terminal_job' &&
        r.thread_id === threadId
    )
    .map((r, i) => ({
      id: `${r.terminal_id ?? i}`,
      label: `${r.detail || 'background command'}`,
      ...(r.tool_call_id ? { toolCallId: `${r.tool_call_id}` } : {}),
    }))
}

export type DevboxAwakeTone =
  | 'success'
  | 'warning'
  | 'info'
  | 'neutral'
  | 'danger'

export type DevboxAwakeStatus = {
  label: string
  tone: DevboxAwakeTone
}

type AwakeInput = Pick<
  DevboxInstanceTinyFragment,
  'status' | 'keepAwakeUntil' | 'foregroundState' | 'statusReason'
> &
  Partial<Pick<DevboxInstanceTinyFragment, 'awakeSince'>> & {
    idleState?: DevboxInstanceFragment['idleState']
    keepAwakeBy?: DevboxInstanceFragment['keepAwakeBy']
  }

// the status reason of a suspended instance the gateway is waking (see the gateway's reportResuming)
export const RESUMING_REASON = 'resuming'

export function getDevboxAwakeStatus(
  instance: AwakeInput,
  { now = new Date(), resuming = false } = {}
): DevboxAwakeStatus {
  if (resuming) return { label: 'Resuming…', tone: 'info' }

  switch (instance.status) {
    case DevboxInstanceStatus.Provisioning:
      // the gateway reports a suspended box it's waking as provisioning
      if (instance.statusReason === RESUMING_REASON)
        return { label: 'Resuming…', tone: 'info' }
      return { label: 'Starting…', tone: 'info' }
    case DevboxInstanceStatus.Pending:
      return { label: 'Starting…', tone: 'info' }
    case DevboxInstanceStatus.Snapshotting:
      return { label: 'Snapshotting…', tone: 'info' }
    case DevboxInstanceStatus.Suspended:
      return { label: 'Suspended', tone: 'neutral' }
    case DevboxInstanceStatus.Completed:
      return { label: 'Completed', tone: 'neutral' }
    case DevboxInstanceStatus.Cancelled:
      return { label: 'Stopped', tone: 'neutral' }
    case DevboxInstanceStatus.Failed:
      return {
        label: instance.statusReason
          ? `Failed · ${instance.statusReason}`
          : 'Failed',
        tone: 'danger',
      }
    default:
      break
  }

  if (instance.foregroundState === DevboxForegroundState.RequiresAction)
    return { label: 'Awake · needs you', tone: 'warning' }

  if (isKeptAwake(instance, now)) {
    const by = instance.keepAwakeBy?.name
    return {
      label: `Kept awake until ${dayjs(instance.keepAwakeUntil).format('h:mm A')}${by ? ` by ${by}` : ''}`,
      tone: 'success',
    }
  }

  const idle = instance.idleState
  // a deadline from before the instance woke, or long past, belongs to an
  // earlier suspend, not to this run
  const stale =
    !!idle?.suspendsAt &&
    ((!!instance.awakeSince &&
      dayjs(idle.suspendsAt).isBefore(instance.awakeSince)) ||
      dayjs(now).diff(idle.suspendsAt, 'second') > SUSPENDING_SOON_SECONDS)
  if (idle?.idle && idle.suspendsAt && !stale) {
    const seconds = Math.max(0, dayjs(idle.suspendsAt).diff(now, 'second'))
    const mins = Math.ceil(seconds / 60)
    return {
      label:
        seconds < 60
          ? `Idle · suspends in ${seconds}s`
          : `Idle · suspends in ${mins} min`,
      tone: seconds <= SUSPENDING_SOON_SECONDS ? 'warning' : 'neutral',
    }
  }

  const reason = idle?.busyReasons?.find(Boolean)
  if (reason)
    return {
      label: `Awake · ${busyReasonLabel(reason)}`,
      tone: 'success',
    }
  if (instance.foregroundState === DevboxForegroundState.Running)
    return { label: 'Awake · agent working', tone: 'success' }
  if (idle?.message)
    return { label: `Awake · ${idle.message}`, tone: 'success' }
  return { label: 'Awake', tone: 'success' }
}

export const isInstanceLive = (status: Nullable<DevboxInstanceStatus>) =>
  status === DevboxInstanceStatus.Running ||
  status === DevboxInstanceStatus.Snapshotting

export const isInstanceTerminal = (status: Nullable<DevboxInstanceStatus>) =>
  status === DevboxInstanceStatus.Completed ||
  status === DevboxInstanceStatus.Cancelled ||
  status === DevboxInstanceStatus.Failed
