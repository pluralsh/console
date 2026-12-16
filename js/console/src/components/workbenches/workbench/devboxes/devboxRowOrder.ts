import { ApolloCache } from '@apollo/client'
import {
  DocumentNode,
  FieldNode,
  FragmentDefinitionNode,
  Kind,
  OperationDefinitionNode,
  SelectionSetNode,
} from 'graphql'

// Devbox rows (instances, threads, interactions) reach clients as live deltas
// that can arrive out of order: the server publishes each change on its own,
// and a burst of changes to one row (worktree progress while a box starts, a
// turn ending as the next one starts) can land older-last. Nothing corrects a
// stale row until it changes again, so their subscriptions don't let Apollo
// write payloads; they go through `writeDevboxRows`, which orders rows by
// updatedAt (stored to the microsecond).
//
// A row's updatedAt covers the whole row, while a response only carries some
// of its fields, so an older delta isn't dropped: it's merged under the cached
// row. Fields the cache has keep their newer values, and the ones it never got
// (a delta's idle state, after a response without it moved updatedAt on) still
// land.

export type DevboxRowTypename =
  | 'DevboxInstance'
  | 'DevboxThread'
  | 'DevboxInteraction'

type Row = { id: string; updatedAt?: Nullable<string> }

const FRAGMENT_NAME = 'DevboxDeltaRow'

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

const fragments = new WeakMap<DocumentNode, Map<string, DocumentNode>>()

// a fragment selecting what `document` selects at `path` (e.g. payload.threads)
// on `typename`, so rows found there can be read and written on their own
function rowFragment(
  document: DocumentNode,
  path: string[],
  typename: DevboxRowTypename
): DocumentNode {
  const key = `${typename}:${path.join('.')}`
  const cached = fragments.get(document)?.get(key)
  if (cached) return cached

  const operation = document.definitions.find(
    (d): d is OperationDefinitionNode => d.kind === Kind.OPERATION_DEFINITION
  )
  let selectionSet: SelectionSetNode | undefined = operation?.selectionSet
  for (const name of path) {
    const field = selectionSet?.selections.find(
      (s): s is FieldNode => s.kind === Kind.FIELD && s.name.value === name
    )
    selectionSet = field?.selectionSet
  }
  if (!selectionSet)
    throw new Error(`no selection at ${path.join('.')} in the devbox delta`)

  const fragment: FragmentDefinitionNode = {
    kind: Kind.FRAGMENT_DEFINITION,
    name: { kind: Kind.NAME, value: FRAGMENT_NAME },
    typeCondition: {
      kind: Kind.NAMED_TYPE,
      name: { kind: Kind.NAME, value: typename },
    },
    selectionSet,
  }
  const doc: DocumentNode = {
    kind: Kind.DOCUMENT,
    definitions: [
      fragment,
      ...document.definitions.filter(
        (d) => d.kind === Kind.FRAGMENT_DEFINITION
      ),
    ],
  }
  fragments.set(document, (fragments.get(document) ?? new Map()).set(key, doc))
  return doc
}

const isPlainObject = (v: unknown): v is Record<string, unknown> =>
  !!v && typeof v === 'object' && !Array.isArray(v)

// `older` with every value `newer` has laid over it
function layer(older: unknown, newer: unknown): unknown {
  if (newer === undefined) return older
  if (!isPlainObject(older) || !isPlainObject(newer)) return newer
  const out: Record<string, unknown> = { ...older }
  for (const [k, v] of Object.entries(newer)) out[k] = layer(older[k], v)
  return out
}

// Writes the rows a delta carries at `path` of `document` (its subscription),
// each as it should stand: as given when it's at least as new as the cached
// row, else under the cached row's values. Returns which rows were current,
// for callers that act on more than the cache.
export function writeDevboxRows<T extends Row>(
  cache: ApolloCache<unknown>,
  document: DocumentNode,
  path: string[],
  typename: DevboxRowTypename,
  rows: Nullable<Nullable<T>[]>
): { current: T[]; stale: T[] } {
  const fragment = rowFragment(document, path, typename)
  const current: T[] = []
  const stale: T[] = []
  for (const row of rows ?? []) {
    if (!row?.id) continue
    const id = cache.identify({ __typename: typename, id: row.id })
    const cached = id
      ? cache.readFragment<Record<string, unknown>>({
          id,
          fragment,
          fragmentName: FRAGMENT_NAME,
          returnPartialData: true,
        })
      : null
    const fresh =
      !cached ||
      isAtLeastAsNew(row.updatedAt, cached.updatedAt as Nullable<string>)
    ;(fresh ? current : stale).push(row)
    cache.writeFragment({
      id,
      fragment,
      fragmentName: FRAGMENT_NAME,
      data: fresh ? row : layer(row, cached),
    })
  }
  return { current, stale }
}
