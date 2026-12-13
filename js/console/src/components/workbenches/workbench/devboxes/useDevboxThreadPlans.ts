import { useDevboxPlanDocumentsQuery } from 'generated/graphql'
import { useEffect, useMemo } from 'react'
import { mergePlans } from './devboxPlans'
import { useDevboxPlans } from './devboxPlansStore'

/**
 * The plans of one thread: what the daemon lists, refreshed whenever the
 * timeline shows the thread touching a plan, merged with what the timeline has
 * shown so far. Nothing is asked of a box that isn't running.
 */
export function useDevboxThreadPlans(
  instanceId: Nullable<string>,
  thread: Nullable<{ id: string; sessionId?: Nullable<string> }>,
  live: boolean
) {
  const seen = useDevboxPlans(instanceId, thread?.sessionId)
  const { data, refetch } = useDevboxPlanDocumentsQuery({
    variables: { instanceId: instanceId ?? '', threadId: thread?.id },
    skip: !instanceId || !thread || !live,
    fetchPolicy: 'cache-and-network',
  })
  // a plan the thread just wrote, or rewrote, changes what the list holds
  const touched = seen.map((p) => `${p.path}@${p.updatedAt}`).join('|')
  useEffect(() => {
    if (touched && instanceId && thread && live) refetch().catch(() => {})
  }, [touched, instanceId, thread?.id, live, refetch])

  return useMemo(
    () => mergePlans(data?.devboxPlanDocuments, seen),
    [data?.devboxPlanDocuments, seen]
  )
}
