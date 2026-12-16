import {
  DevboxPullRequestFragment,
  PrStatus,
  useDevboxPullRequestsQuery,
} from 'generated/graphql'
import { useMemo } from 'react'
import { mapExistingNodes } from 'utils/graphql'

// console polls the scm for merges and closes, so this picks them up without a reload
const POLL_INTERVAL = 60_000

// the instance's pull requests; every caller shares the one cached query, so `poll` only needs to be set once
export function useDevboxPullRequests(
  instanceId: Nullable<string>,
  { poll = false }: { poll?: boolean } = {}
) {
  const { data, loading, error, refetch } = useDevboxPullRequestsQuery({
    variables: { devboxInstanceId: instanceId ?? '' },
    skip: !instanceId,
    fetchPolicy: 'cache-and-network',
    nextFetchPolicy: 'cache-first',
    pollInterval: poll ? POLL_INTERVAL : 0,
  })
  const pullRequests = useMemo(
    () => mapExistingNodes(data?.pullRequests),
    [data?.pullRequests]
  )
  const open = useMemo(() => openPullRequests(pullRequests), [pullRequests])
  return {
    pullRequests,
    open,
    refetch,
    loading: loading && !data,
    error: data ? undefined : error,
  }
}

export const openPullRequests = (prs: DevboxPullRequestFragment[]) =>
  prs.filter((pr) => pr.status === PrStatus.Open)

// the state the pull requests tab's icon shows: open while any is, then merged, then closed
export function pullRequestsStatus(
  prs: Pick<DevboxPullRequestFragment, 'status'>[]
): Nullable<PrStatus> {
  return [PrStatus.Open, PrStatus.Merged, PrStatus.Closed].find((s) =>
    prs.some((pr) => pr.status === s)
  )
}

// pull requests, whatever their state, by the thread they were opened from
export function pullRequestsByThread(prs: DevboxPullRequestFragment[]) {
  const byThread = new Map<string, DevboxPullRequestFragment[]>()
  for (const pr of prs) {
    const id = pr.devboxThread?.id
    if (id) byThread.set(id, [...(byThread.get(id) ?? []), pr])
  }
  return byThread
}
