import usePersistedState from 'components/hooks/usePersistedState'
import { toggleListValue } from 'components/utils/display/DisplayPanel'
import { DevboxInstanceTinyFragment } from 'generated/graphql'
import { useCallback } from 'react'

export type DevboxScope = 'all' | 'yours' | 'favorites'

export const DEVBOX_SCOPES: { key: DevboxScope; label: string }[] = [
  { key: 'all', label: 'All' },
  { key: 'yours', label: 'Yours' },
  { key: 'favorites', label: 'Favorites' },
]

// a stored scope from before some were dropped falls back to All
export const toDevboxScope = (value: unknown): DevboxScope =>
  DEVBOX_SCOPES.some(({ key }) => key === value)
    ? (value as DevboxScope)
    : 'all'

type ScopeInput = Pick<DevboxInstanceTinyFragment, 'id'> & {
  user?: Nullable<{ id: string }>
}

export function inDevboxScope(
  instance: ScopeInput,
  scope: DevboxScope,
  { userId, favoriteIds }: { userId: Nullable<string>; favoriteIds: string[] }
) {
  switch (scope) {
    case 'favorites':
      return favoriteIds.includes(instance.id)
    case 'yours':
      return !!userId && instance.user?.id === userId
    default:
      return true
  }
}

export type DevboxSort = 'activity' | 'name'

type SortInput = Pick<
  DevboxInstanceTinyFragment,
  'id' | 'name' | 'lastActivityAt'
>

// by last activity (newest first when descending) or by name (A to Z when
// ascending)
export function sortDevboxInstances<T extends SortInput>(
  instances: T[],
  sort: DevboxSort,
  descending: boolean
) {
  const compare =
    sort === 'name'
      ? (a: T, b: T) => (a.name || a.id).localeCompare(b.name || b.id)
      : (a: T, b: T) =>
          (a.lastActivityAt ?? '').localeCompare(b.lastActivityAt ?? '')
  return instances.toSorted((a, b) =>
    descending ? compare(b, a) : compare(a, b)
  )
}

type SearchInput = Pick<
  DevboxInstanceTinyFragment,
  'name' | 'shortSummary' | 'summary'
> & { user?: Nullable<{ name?: Nullable<string>; email?: Nullable<string> }> }

// by name, what it's working on, or who started it
export function matchesDevboxSearch(instance: SearchInput, search: string) {
  const needle = search.trim().toLowerCase()
  if (!needle) return true
  return [
    instance.name,
    instance.shortSummary,
    instance.summary,
    instance.user?.name,
    instance.user?.email,
  ].some((field) => field?.toLowerCase().includes(needle))
}

function parseIds(value: unknown): string[] {
  if (!Array.isArray(value)) return []
  return value.filter((id): id is string => typeof id === 'string')
}

const NO_FAVORITES: string[] = []

// kept in the browser, like workbench favorites. usePersistedState doesn't
// sync across instances, so call this once per page
export function useDevboxFavorites() {
  const [favoriteIds, setFavoriteIds] = usePersistedState(
    'devbox-favorites',
    NO_FAVORITES,
    0,
    parseIds
  )
  const toggleFavorite = useCallback(
    (id: string) => setFavoriteIds((ids) => toggleListValue(ids, id)),
    [setFavoriteIds]
  )

  return { favoriteIds, toggleFavorite }
}
