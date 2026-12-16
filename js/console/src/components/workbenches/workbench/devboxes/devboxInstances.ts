import { DevboxInstanceTinyFragment } from 'generated/graphql'
import { isInstanceLive } from './devboxIdle'
import {
  DevboxInstanceCondition,
  instanceCondition,
} from './DevboxInstanceStatusIcon'

// what needs someone first, then in the order of the jobs list's statuses
const GROUP_ORDER = [
  'needsYou',
  'running',
  'starting',
  'suspended',
  'completed',
  'failed',
  'stopped',
] as const satisfies DevboxInstanceCondition[]

type InstanceGroupKey = (typeof GROUP_ORDER)[number]

function groupOf(instance: DevboxInstanceTinyFragment): InstanceGroupKey {
  const condition = instanceCondition(instance)
  // passing states, too brief for groups of their own
  if (condition === 'resuming') return 'starting'
  if (condition === 'snapshotting') return 'running'
  return condition
}

export const instanceName = ({
  id,
  name,
}: Pick<DevboxInstanceTinyFragment, 'id' | 'name'>) => name || id.slice(0, 8)

export const lastActive = (i: DevboxInstanceTinyFragment) =>
  i.lastActivityAt ?? i.insertedAt

const activeTime = (i: DevboxInstanceTinyFragment) =>
  new Date(lastActive(i) ?? 0).getTime()

// the groups with instances in them, each latest activity first
export function groupInstances(instances: DevboxInstanceTinyFragment[]) {
  const sorted = instances.toSorted((a, b) => activeTime(b) - activeTime(a))
  return GROUP_ORDER.map((key) => ({
    key,
    instances: sorted.filter((i) => groupOf(i) === key),
  })).filter((g) => g.instances.length > 0)
}

// what an instance's sessions are up to, eg "1 running" and "2 waiting"
export function sessionActivity(
  instance: DevboxInstanceTinyFragment
): string[] {
  if (!isInstanceLive(instance.status)) return []
  return [
    { count: instance.runningThreads, state: 'running' },
    { count: instance.waitingThreads, state: 'waiting' },
  ].flatMap(({ count, state }) => (count ? [`${count} ${state}`] : []))
}
