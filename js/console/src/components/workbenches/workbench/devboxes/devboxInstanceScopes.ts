import usePersistedState from 'components/hooks/usePersistedState'
import { toggleListValue } from 'components/utils/display/DisplayPanel'
import { DevboxInstanceTinyFragment } from 'generated/graphql'
import { useCallback } from 'react'
import {
  DevboxInstanceCondition,
  instanceCondition,
} from './DevboxInstanceStatusIcon'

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

export type DevboxSwitcherGroupKey =
  | 'favorites'
  | 'running'
  | 'starting'
  | 'suspended'
  | 'ended'

type SwitcherInput = Pick<
  DevboxInstanceTinyFragment,
  | 'id'
  | 'status'
  | 'statusReason'
  | 'foregroundState'
  | 'needsReview'
  | 'lastActivityAt'
>

// the switcher's status groups, in order, by the conditions each takes, the
// first being the one its header's icon shows. running includes what needs
// review (it is running, and its row's icon says so)
const SWITCHER_STATUSES: {
  key: Exclude<DevboxSwitcherGroupKey, 'favorites'>
  label: string
  conditions: [DevboxInstanceCondition, ...DevboxInstanceCondition[]]
}[] = [
  { key: 'running', label: 'Running', conditions: ['running', 'needsYou'] },
  { key: 'starting', label: 'Starting', conditions: ['starting', 'resuming'] },
  {
    key: 'suspended',
    label: 'Suspended',
    conditions: ['suspended', 'snapshotting'],
  },
  {
    key: 'ended',
    label: 'Ended',
    conditions: ['completed', 'stopped', 'failed'],
  },
]

// whether a switcher row needs its own status icon: only when it says more
// than its group's header, which it never does for favorites (their header is
// a star, whatever state they're in)
export function switcherRowShowsStatus(
  group: DevboxSwitcherGroupKey,
  instance: Parameters<typeof instanceCondition>[0]
) {
  const header = SWITCHER_STATUSES.find(({ key }) => key === group)
    ?.conditions[0]
  return instanceCondition(instance) !== header
}

// The instance switcher's groups: favorites on top, then the rest by status,
// running first, then starting, then suspended. Within a group, what needs review leads,
// then the most recently active
export function devboxSwitcherGroups<T extends SwitcherInput>(
  instances: T[],
  favoriteIds: string[]
) {
  const ordered = (list: T[]) =>
    list.toSorted(
      (a, b) =>
        Number(instanceCondition(b) === 'needsYou') -
          Number(instanceCondition(a) === 'needsYou') ||
        (b.lastActivityAt ?? '').localeCompare(a.lastActivityAt ?? '')
    )
  const favorite = (i: T) => favoriteIds.includes(i.id)
  const rest = instances.filter((i) => !favorite(i))
  const groups: {
    key: DevboxSwitcherGroupKey
    label: string
    instances: T[]
  }[] = [
    {
      key: 'favorites',
      label: 'Favorites',
      instances: ordered(instances.filter(favorite)),
    },
    ...SWITCHER_STATUSES.map(({ key, label, conditions }) => ({
      key,
      label,
      instances: ordered(
        rest.filter((i) => conditions.includes(instanceCondition(i)))
      ),
    })),
  ]
  return groups.filter((group) => group.instances.length > 0)
}
