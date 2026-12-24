import { QueryClient } from '@tanstack/react-query'
import { describe, expect, it } from 'vitest'

import {
  resetClusterKubernetesQueries,
  isClusterKubernetesQuery,
} from './queryClient'

describe('isClusterKubernetesQuery', () => {
  it('matches generated KAS queries and keys naming the cluster', () => {
    expect(
      isClusterKubernetesQuery(
        { queryKey: [{ _id: 'getPods', baseURL: '' }] },
        'cluster-1'
      )
    ).toBe(true)
    expect(
      isClusterKubernetesQuery(
        { queryKey: ['something', 'clusterId ', 'cluster-1'] },
        'cluster-1'
      )
    ).toBe(true)
    expect(
      isClusterKubernetesQuery({ queryKey: ['agent-run', 'diff'] }, 'cluster-1')
    ).toBe(false)
  })

  it('drops the cached data of only those queries', async () => {
    const client = new QueryClient()

    client.setQueryData([{ _id: 'getPods' }], 1)
    client.setQueryData(['agent-run'], 2)
    await resetClusterKubernetesQueries(client, 'cluster-1')

    expect(client.getQueryData([{ _id: 'getPods' }])).toBeUndefined()
    expect(client.getQueryData(['agent-run'])).toBe(2)
  })
})
