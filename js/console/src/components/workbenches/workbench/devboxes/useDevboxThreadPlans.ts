import {
  DevboxThreadFragment,
  useDevboxPlanDocumentsQuery,
} from 'generated/graphql'
import { isNonNullable } from 'utils/isNonNullable'
import { useEffect, useMemo } from 'react'
import { mergePlans } from './devboxPlans'
import { useDevboxPlans } from './devboxPlansStore'
import { rootThread } from './devboxThreads'

/**
 * The plans of one thread: what the daemon lists, refreshed whenever the
 * timeline shows the thread touching a plan, merged with what the timeline has
 * shown so far. Nothing is asked of a box that isn't running.
 */
export function useDevboxThreadPlans(
  instanceId: Nullable<string>,
  thread: Nullable<DevboxThreadFragment>,
  threads: Nullable<Nullable<DevboxThreadFragment>[]>,
  live: boolean
) {
  // a subagent's plans are its thread's: its timeline is a session of its own
  const sessionIds = (threads ?? [])
    .filter(isNonNullable)
    .filter(
      (t) => t.id === thread?.id || rootThread(threads, t)?.id === thread?.id
    )
    .map((t) => t.sessionId)
  const seen = useDevboxPlans(instanceId, sessionIds)
  const threadId = thread?.id
  const { data, refetch } = useDevboxPlanDocumentsQuery({
    variables: { instanceId: instanceId ?? '', threadId },
    skip: !instanceId || !threadId || !live,
    fetchPolicy: 'cache-and-network',
  })
  // a plan the thread just wrote, or rewrote, changes what the list holds
  const touched = seen.map((p) => `${p.path}@${p.updatedAt}`).join('|')
  useEffect(() => {
    if (touched && instanceId && threadId && live) refetch().catch(() => {})
  }, [touched, instanceId, threadId, live, refetch])

  return useMemo(
    () => mergePlans(data?.devboxPlanDocuments, seen),
    [data?.devboxPlanDocuments, seen]
  )
}
