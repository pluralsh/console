import usePersistedState from 'components/hooks/usePersistedState'
import { toggleListValue } from 'components/utils/display/DisplayPanel'
import { DevboxInstanceTinyFragment } from 'generated/graphql'
import { useCallback } from 'react'

export type DevboxScope = 'favorites' | 'yours' | 'team' | 'jobs' | 'all'

export const DEVBOX_SCOPES: { key: DevboxScope; label: string }[] = [
  { key: 'favorites', label: 'Favorites' },
  { key: 'yours', label: 'Yours' },
  { key: 'team', label: 'Team' },
  { key: 'jobs', label: 'From jobs' },
  { key: 'all', label: 'All' },
]

type ScopeInput = Pick<DevboxInstanceTinyFragment, 'id' | 'agentRunId'> & {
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
    case 'team':
      return instance.user?.id !== userId
    // started by an agent run, as a workbench job's are
    case 'jobs':
      return !!instance.agentRunId
    default:
      return true
  }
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
