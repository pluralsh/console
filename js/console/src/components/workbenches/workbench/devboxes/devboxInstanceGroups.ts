import { ListGroup } from 'components/workbenches/common/WorkbenchGroupedList'
import { DevboxInstanceTinyFragment } from 'generated/graphql'
import {
  DevboxInstanceCondition,
  instanceCondition,
} from './DevboxInstanceStatusIcon'

export type DevboxGroupKey =
  | 'needsReview'
  | 'running'
  | 'starting'
  | 'suspended'
  | 'ended'

export type DevboxGroupDef = {
  key: DevboxGroupKey
  label: string
  color: ListGroup<DevboxGroupKey>['color']
  conditions: DevboxInstanceCondition[]
}

// the main states, Linear-style: what needs someone first, then what's
// working, then what's asleep or over
export const DEVBOX_GROUPS: DevboxGroupDef[] = [
  {
    key: 'needsReview',
    label: 'Needs review',
    color: 'icon-warning',
    conditions: ['needsYou'],
  },
  {
    key: 'running',
    label: 'Running',
    color: 'icon-success',
    conditions: ['running'],
  },
  {
    key: 'starting',
    label: 'Starting',
    color: 'icon-info',
    conditions: ['starting', 'resuming'],
  },
  {
    key: 'suspended',
    label: 'Suspended',
    color: 'icon-xlight',
    conditions: ['snapshotting', 'suspended'],
  },
  {
    key: 'ended',
    label: 'Ended',
    color: 'icon-light',
    conditions: ['completed', 'stopped', 'failed'],
  },
]

export type DevboxInstanceGroupInput = Pick<
  DevboxInstanceTinyFragment,
  | 'status'
  | 'statusReason'
  | 'foregroundState'
  | 'needsReview'
  | 'lastActivityAt'
>

// most recently active first
export const byLastActivity = <T extends { lastActivityAt?: Nullable<string> }>(
  a: T,
  b: T
) => (b.lastActivityAt ?? '').localeCompare(a.lastActivityAt ?? '')

// the instances in each state, most recently active first, skipping states
// with none
export function groupDevboxInstances<T extends DevboxInstanceGroupInput>(
  instances: T[]
) {
  return DEVBOX_GROUPS.map((group) => ({
    ...group,
    instances: instances
      .filter((i) => group.conditions.includes(instanceCondition(i)))
      .toSorted(byLastActivity),
  })).filter((group) => group.instances.length > 0)
}
