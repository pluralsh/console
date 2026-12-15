import {
  ApolloCache,
  DocumentNode,
  gql,
  OperationVariables,
} from '@apollo/client'

// Devbox rows (instances, threads, interactions) reach clients as live deltas
// that can arrive out of order: the server publishes each change on its own,
// and a burst of changes to one row (worktree progress while a box starts, a
// turn ending as the next one starts) can land older-last. Nothing corrects a
// stale row until it changes again, so its subscriptions don't let Apollo
// write their payloads; they go through `writeDevboxDelta`, which drops any row
// older than the cached one, by its updatedAt (stored to the microsecond).

export type DevboxRowTypename =
  | 'DevboxInstance'
  | 'DevboxThread'
  | 'DevboxInteraction'

type Row = { id: string; updatedAt?: Nullable<string> }

const VERSION_FRAGMENTS: Record<DevboxRowTypename, DocumentNode> = {
  DevboxInstance: gql`
    fragment DevboxInstanceVersion on DevboxInstance {
      updatedAt
    }
  `,
  DevboxThread: gql`
    fragment DevboxThreadVersion on DevboxThread {
      updatedAt
    }
  `,
  DevboxInteraction: gql`
    fragment DevboxInteractionVersion on DevboxInteraction {
      updatedAt
    }
  `,
}

// whether `incoming` is at least as new as `existing`; a row missing either
// can't be ordered, so it's taken
export function isAtLeastAsNew(
  incoming: Nullable<string>,
  existing: Nullable<string>
): boolean {
  if (!incoming || !existing) return true
  // same-format ISO 8601 strings order as text, which keeps the microseconds
  // Date.parse would drop
  if (incoming.length === existing.length) return incoming >= existing
  return Date.parse(incoming) >= Date.parse(existing)
}

// whether the cache already has a newer copy of the row
export function isStaleDevboxRow(
  cache: ApolloCache<unknown>,
  typename: DevboxRowTypename,
  row: Nullable<Row>
): boolean {
  if (!row?.id) return false
  const id = cache.identify({ __typename: typename, id: row.id })
  if (!id) return false
  const cached = cache.readFragment<{ updatedAt?: Nullable<string> }>({
    id,
    fragment: VERSION_FRAGMENTS[typename],
  })
  return !!cached && !isAtLeastAsNew(row.updatedAt, cached.updatedAt)
}

// the rows the cache doesn't already have newer copies of
export function freshDevboxRows<T extends Row>(
  cache: ApolloCache<unknown>,
  typename: DevboxRowTypename,
  rows: Nullable<Nullable<T>[]>
): T[] {
  return (rows ?? []).filter(
    (row): row is T => !!row && !isStaleDevboxRow(cache, typename, row)
  )
}

// writes a subscription result the way Apollo does for a cached subscription,
// for subscriptions run with fetchPolicy 'no-cache' so stale rows can be
// dropped from `result` first
export function writeDevboxDelta(
  cache: ApolloCache<unknown>,
  query: DocumentNode,
  variables: OperationVariables,
  result: object
) {
  cache.write({ dataId: 'ROOT_SUBSCRIPTION', query, variables, result })
}
