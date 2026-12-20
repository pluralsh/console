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

// the dashboard changed whose identity it reads a cluster with, so what it read before may be out of bounds now
export function invalidateClusterKubernetesQueries(
  client: QueryClient,
  clusterId: string
) {
  return client.invalidateQueries({
    predicate: (query) => isClusterKubernetesQuery(query, clusterId),
  })
}

onTemporaryClusterCredentialChange((clusterId) => {
  invalidateClusterKubernetesQueries(queryClient, clusterId)
})
