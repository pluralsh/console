import { Tooltip, WarningIcon } from '@pluralsh/design-system'
import {
  DevboxForegroundState,
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
  IssueStatus,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { AgentTodoIcon } from 'components/ai/common/AgentTodosTimeline'
import { IssueStatusGlyph } from 'components/workbenches/common/IssueStatusGlyph'
import { ComponentProps } from 'react'
import styled from 'styled-components'
import { JOB_STATUS_COLORS, JobStatusIcon } from '../WorkbenchJobsGroupedList'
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

// the jobs' status for each, which colors its group, and gives the icon of those
// neither the issues nor the agent to-dos have one for
const JOB_STATUS: Record<
  Exclude<DevboxInstanceCondition, 'needsYou'>,
  WorkbenchJobStatus
> = {
  starting: WorkbenchJobStatus.Pending,
  resuming: WorkbenchJobStatus.Pending,
  running: WorkbenchJobStatus.Running,
  snapshotting: WorkbenchJobStatus.Running,
  suspended: WorkbenchJobStatus.Paused,
  completed: WorkbenchJobStatus.Successful,
  stopped: WorkbenchJobStatus.Cancelled,
  failed: WorkbenchJobStatus.Failed,
}

// the agent to-dos' icons, with an unfilled check
const TODO_STATE: Partial<
  Record<DevboxInstanceCondition, ComponentProps<typeof AgentTodoIcon>['state']>
> = {
  starting: 'notStarted',
  resuming: 'notStarted',
  completed: 'done',
}

export const conditionColor = (condition: DevboxInstanceCondition) =>
  condition === 'needsYou'
    ? 'icon-warning'
    : JOB_STATUS_COLORS[JOB_STATUS[condition]]

export function ConditionIcon({
  condition,
  size = 14,
}: {
  condition: DevboxInstanceCondition
  size?: number
}) {
  // as a job's action awaiting approval
  if (condition === 'needsYou')
    return (
      <WarningIcon
        size={size}
        color="icon-warning"
      />
    )
  // as an issue in progress
  if (condition === 'running' || condition === 'snapshotting')
    return (
      <IssueStatusGlyph
        status={IssueStatus.InProgress}
        size={size}
      />
    )
  const todoState = TODO_STATE[condition]
  if (todoState)
    return (
      <AgentTodoIcon
        state={todoState}
        size={size}
      />
    )
  return (
    <JobStatusIcon
      status={JOB_STATUS[condition]}
      size={size}
    />
  )
}

export function DevboxInstanceStatusIcon({
  instance,
  resuming = false,
}: {
  instance: StatusInput
  // a resume asked for that the server hasn't reported yet
  resuming?: boolean
}) {
  const condition =
    resuming && instance.status === DevboxInstanceStatus.Suspended
      ? 'resuming'
      : instanceCondition(instance)
  const label = CONDITION_LABEL[condition]

  return (
    <Tooltip
      label={label}
      placement="top"
    >
      <IconSC
        role="img"
        aria-label={label}
        data-condition={condition}
      >
        <ConditionIcon condition={condition} />
      </IconSC>
    </Tooltip>
  )
}

const IconSC = styled.span({ display: 'flex', flexShrink: 0 })
