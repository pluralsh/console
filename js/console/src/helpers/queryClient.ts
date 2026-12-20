import { Query, QueryClient } from '@tanstack/react-query'

import { onTemporaryClusterCredentialChange } from './temporaryCredentialStore'

export const queryClient = new QueryClient()

// whether `query` may hold data read from `clusterId`'s kubernetes api. The generated KAS query keys don't name the
// cluster (they all share the same base url), so every generated one counts, along with any key naming the cluster
export function isClusterKubernetesQuery(
  query: Pick<Query, 'queryKey'>,
  clusterId: string
) {
  const [first] = query.queryKey
  const generated =
    !!first && typeof first === 'object' && '_id' in (first as object)

  return generated || JSON.stringify(query.queryKey).includes(clusterId)
}

// the dashboard changed whose identity it reads a cluster with, so what it read before may be out of bounds now.
// Resetting, not just invalidating, drops the cached data: views that ignore a refetch's error (eg a forbidden list
// once a temporary credential stops) must not keep showing what only the elevated identity could read
export function resetClusterKubernetesQueries(
  client: QueryClient,
  clusterId: string
) {
  return client.resetQueries({
    predicate: (query) => isClusterKubernetesQuery(query, clusterId),
  })
}

onTemporaryClusterCredentialChange((clusterId) => {
  resetClusterKubernetesQueries(queryClient, clusterId)
})
