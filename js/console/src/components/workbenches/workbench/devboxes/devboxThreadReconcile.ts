import { ApolloCache, useApolloClient } from '@apollo/client'
import {
  DevboxInstanceThreadsQuery,
  DevboxThreadFragment,
  DevboxThreadStage,
} from 'generated/graphql'
import { DevboxInstanceThreadsDocument } from 'generated/graphql-documents'
import { useEffect } from 'react'
import { isDocumentHidden } from 'utils/visibility'
import { writeDevboxRows } from './devboxRowOrder'

// A thread leaves running (or needs review) on one live update, and when that update never reaches the client the
// thread stays running until a reload (seen on mgmt: the box went idle, console had it idle, the tab never heard).
// So while any thread isn't completed, its rows are re-read now and then and written like live updates, ordered by
// updatedAt, so an older read can't put a newer state back.
export const THREAD_RECONCILE_INTERVAL_MS = 15_000

export const awaitsThreadUpdate = (
  threads: Nullable<Nullable<Pick<DevboxThreadFragment, 'stage'>>[]>
) => (threads ?? []).some((t) => !!t && t.stage !== DevboxThreadStage.Completed)

export function reconcileThreads(
  cache: ApolloCache<unknown>,
  data: Nullable<DevboxInstanceThreadsQuery>
) {
  return writeDevboxRows(
    cache,
    DevboxInstanceThreadsDocument,
    ['devboxInstance', 'threads'],
    'DevboxThread',
    data?.devboxInstance?.threads
  )
}

export function useThreadReconcile(instanceId: string, enabled: boolean) {
  const client = useApolloClient()
  useEffect(() => {
    if (!instanceId || !enabled) return
    const timer = setInterval(() => {
      if (isDocumentHidden()) return
      client
        .query({
          query: DevboxInstanceThreadsDocument,
          variables: { id: instanceId },
          fetchPolicy: 'no-cache',
        })
        .then(
          ({ data }) => reconcileThreads(client.cache, data),
          () => undefined
        )
    }, THREAD_RECONCILE_INTERVAL_MS)
    return () => clearInterval(timer)
  }, [client, instanceId, enabled])
}
