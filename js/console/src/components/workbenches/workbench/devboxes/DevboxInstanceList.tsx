import {
  AppIcon,
  Button,
  Chip,
  PlusIcon,
  Radio,
  StarIcon,
  Tooltip,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { FlowFavoriteButton } from 'components/flows/FlowFavoriteButton'
import usePersistedState from 'components/hooks/usePersistedState'
import { GqlError } from 'components/utils/Alert'
import {
  DisplayButton,
  DisplayFilterSection,
  DisplayPanel,
  DisplayRadioGroup,
  DisplaySection,
  DisplaySortHeader,
  useDisplaySidecar,
} from 'components/utils/display/DisplayPanel'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { TRUNCATE } from 'components/utils/truncate'
import { WorkbenchEmptyText } from 'components/workbenches/common/WorkbenchEmptyState'
import {
  GroupRowDateSC,
  GroupRowLinkSC,
  GroupRowRaisedSC,
  GroupRowSC,
  ListGroupHeader,
  ListGroupSC,
} from 'components/workbenches/common/WorkbenchGroupedList'
import { WorkbenchJobPrChip } from 'components/workbenches/common/WorkbenchJobPrIcon'
import { WorkbenchSearchInput } from 'components/workbenches/common/WorkbenchSearchInput'
import {
  DevboxInstanceTinyFragment,
  SortDirection,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { ReactNode, useState } from 'react'
import { Link } from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { formatShortAge } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import { WORKBENCH_JOB_FALLBACK_POLL_INTERVAL } from '../job/usePollWhileRunning'
import { WorkbenchPageLayout } from '../Workbench'
import {
  CONDITION_LABEL,
  DevboxInstanceStatusIcon,
  instanceCondition,
} from './DevboxInstanceStatusIcon'
import {
  DEVBOX_GROUPS,
  DevboxGroupKey,
  groupDevboxInstances,
} from './devboxInstanceGroups'
import {
  DEVBOX_SCOPES,
  DevboxSort,
  inDevboxScope,
  matchesDevboxSearch,
  sortDevboxInstances,
  toDevboxScope,
  useDevboxFavorites,
} from './devboxInstanceScopes'
import { useDevboxWorkbenchDeltas } from './useDevboxWorkbenchDeltas'

const PAGE_SIZE = 100

type ListGroupKey = DevboxGroupKey | 'favorites'

const STATUS_OPTIONS = DEVBOX_GROUPS.map(({ key }) => key)
const STATUS_LABELS = Object.fromEntries(
  DEVBOX_GROUPS.map(({ key, label }) => [key, label])
) as Record<DevboxGroupKey, string>

type DisplayState = {
  statuses: DevboxGroupKey[]
  sort: DevboxSort
  direction: SortDirection
}

// every live state; ended instances only when asked for
const DEFAULT_DISPLAY: DisplayState = {
  statuses: STATUS_OPTIONS.filter((key) => key !== 'ended'),
  sort: 'activity',
  direction: SortDirection.Desc,
}

const isDefaultDisplay = ({ statuses, sort, direction }: DisplayState) =>
  statuses.length === DEFAULT_DISPLAY.statuses.length &&
  DEFAULT_DISPLAY.statuses.every((s) => statuses.includes(s)) &&
  sort === DEFAULT_DISPLAY.sort &&
  direction === DEFAULT_DISPLAY.direction

// A workbench's devbox instances: scoped to whose they are, searchable, and
// grouped by state under the user's favorites, Linear-style
export function DevboxInstanceList({ workbenchId }: { workbenchId: string }) {
  const { me } = useLogin()
  const [storedScope, setScope] = usePersistedState<string>(
    'devbox-list-scope-v2',
    'all'
  )
  const scope = toDevboxScope(storedScope)
  const [display, setDisplay] = usePersistedState<DisplayState>(
    'devbox-list-display',
    DEFAULT_DISPLAY
  )
  const displaySidecar = useDisplaySidecar(true)
  const [search, setSearch] = useState('')
  // grown rather than paged, so polls and refetches keep what's loaded
  const [limit, setLimit] = useState(PAGE_SIZE)
  const [collapsed, setCollapsed] = useState<ListGroupKey[]>([])
  const { favoriteIds, toggleFavorite } = useDevboxFavorites()
  const showEnded = display.statuses.includes('ended')

  const { data, previousData, loading, error, refetch } =
    useWorkbenchDevboxInstancesQuery({
      variables: {
        id: workbenchId,
        first: limit,
        includeEnded: showEnded,
      },
      skip: !workbenchId,
      fetchPolicy: 'cache-and-network',
      // a workbench MCP approval changes needsReview without an instance delta
      pollInterval: WORKBENCH_JOB_FALLBACK_POLL_INTERVAL,
    })
  useDevboxWorkbenchDeltas(workbenchId, { onInstanceListChange: refetch })
  const result = data ?? previousData
  const connection = result?.workbench?.devboxInstances
  const instances = mapExistingNodes(connection)
  const scopeCtx = { userId: me?.id, favoriteIds }
  const searched = instances.filter((i) => matchesDevboxSearch(i, search))
  const scoped = searched.filter((i) => inDevboxScope(i, scope, scopeCtx))
  // what each status filter would show, before it's applied
  const byStatus = groupDevboxInstances(scoped)
  const statusCounts = Object.fromEntries(
    byStatus.map((group) => [group.key, group.instances.length])
  ) as Partial<Record<DevboxGroupKey, number>>
  const sort = (list: DevboxInstanceTinyFragment[]) =>
    sortDevboxInstances(
      list,
      display.sort,
      display.direction === SortDirection.Desc
    )
  const shownGroups = byStatus.filter((group) =>
    display.statuses.includes(group.key)
  )
  const shown = shownGroups.flatMap((group) => group.instances)
  // the favorites view is just them, by state; elsewhere they sit on top
  const pinFavorites = scope !== 'favorites'
  const favorites = pinFavorites
    ? sort(shown.filter((i) => favoriteIds.includes(i.id)))
    : []
  const groups = [
    ...(favorites.length
      ? [
          {
            key: 'favorites' as const,
            label: 'Favorites',
            color: 'icon-warning' as const,
            icon: (
              <StarIcon
                size={12}
                color="icon-warning"
              />
            ),
            instances: favorites,
          },
        ]
      : []),
    ...shownGroups
      .map((group) => ({
        ...group,
        icon: <DevboxInstanceStatusIcon instance={group.instances[0]} />,
        instances: sort(
          pinFavorites
            ? group.instances.filter((i) => !favoriteIds.includes(i.id))
            : group.instances
        ),
      }))
      .filter((group) => group.instances.length > 0),
  ]
  const startPath = getWorkbenchDevboxStartAbsPath({ workbenchId })
  const more = connection?.pageInfo?.hasNextPage ? '+' : ''

  return (
    <WorkbenchPageLayout
      sidecar={
        displaySidecar.isOpen && (
          <DisplayPanel>
            <DisplayFilterSection
              title="Status"
              options={STATUS_OPTIONS}
              selected={display.statuses}
              counts={statusCounts}
              getLabel={(key) => STATUS_LABELS[key]}
              compact
              onChange={(statuses) => setDisplay({ ...display, statuses })}
            />
            <DisplaySection>
              <DisplaySortHeader
                direction={display.direction}
                onChange={(direction) => setDisplay({ ...display, direction })}
              />
              <DisplayRadioGroup
                value={display.sort}
                onChange={(value) =>
                  setDisplay({ ...display, sort: value as DevboxSort })
                }
              >
                <Radio
                  small
                  value="activity"
                >
                  Last updated
                </Radio>
                <Radio
                  small
                  value="name"
                >
                  Name
                </Radio>
              </DisplayRadioGroup>
            </DisplaySection>
          </DisplayPanel>
        )
      }
      headerActions={
        <>
          <SubheaderStartSC>
            <ScopesSC
              role="tablist"
              aria-label="Whose instances"
            >
              {DEVBOX_SCOPES.map(({ key, label }) => (
                <ScopeTabSC
                  key={key}
                  type="button"
                  role="tab"
                  aria-selected={scope === key}
                  $selected={scope === key}
                  onClick={() => setScope(key)}
                >
                  {label} (
                  {
                    searched.filter((i) => inDevboxScope(i, key, scopeCtx))
                      .length
                  }
                  {more})
                </ScopeTabSC>
              ))}
            </ScopesSC>
          </SubheaderStartSC>
          <SearchSC>
            <WorkbenchSearchInput
              size="small"
              value={search}
              onChange={setSearch}
              placeholder="Find by name, work or person"
            />
          </SearchSC>
          <DisplayButton
            showDot={!isDefaultDisplay(display)}
            expanded={displaySidecar.isOpen}
            onClick={displaySidecar.toggle}
          />
          <Button
            small
            as={Link}
            to={startPath}
            startIcon={<PlusIcon size={12} />}
          >
            New instance
          </Button>
        </>
      }
    >
      <PageSC>
        {error && <GqlError error={error} />}
        {!result && loading ? (
          <RectangleSkeleton
            $height={320}
            $width="100%"
          />
        ) : groups.length === 0 ? (
          <WorkbenchEmptyText>
            {search
              ? 'No instances match your search'
              : scope === 'favorites'
                ? 'Star an instance to keep it here'
                : 'No instances here'}
            {connection?.pageInfo?.hasNextPage && ' among those loaded so far'}
          </WorkbenchEmptyText>
        ) : (
          <ListSC>
            {groups.map((group) => {
              const isCollapsed = collapsed.includes(group.key)
              return (
                <ListGroupSC key={group.key}>
                  <ListGroupHeader
                    group={{
                      key: group.key,
                      label: group.label,
                      color: group.color,
                      count: group.instances.length,
                      icon: group.icon,
                    }}
                    collapsed={isCollapsed}
                    onToggle={() =>
                      setCollapsed((keys) =>
                        isCollapsed
                          ? keys.filter((k) => k !== group.key)
                          : [...keys, group.key]
                      )
                    }
                  />
                  {!isCollapsed &&
                    group.instances.map((instance) => (
                      <InstanceRow
                        key={instance.id}
                        workbenchId={workbenchId}
                        instance={instance}
                        // its state isn't the group's, so it says it
                        showStatus={group.key === 'favorites'}
                        favorited={favoriteIds.includes(instance.id)}
                        onToggleFavorite={() => toggleFavorite(instance.id)}
                      />
                    ))}
                </ListGroupSC>
              )
            })}
          </ListSC>
        )}
        {/* also under an empty result: filters only see the instances loaded
            so far, and older ones may match */}
        {result && connection?.pageInfo?.hasNextPage && (
          <Button
            small
            tertiary
            loading={loading}
            css={{ alignSelf: 'center' }}
            onClick={() => setLimit((l) => l + PAGE_SIZE)}
          >
            Load more instances
          </Button>
        )}
      </PageSC>
    </WorkbenchPageLayout>
  )
}

function InstanceRow({
  workbenchId,
  instance,
  showStatus,
  favorited,
  onToggleFavorite,
}: {
  workbenchId: string
  instance: DevboxInstanceTinyFragment
  showStatus: boolean
  favorited: boolean
  onToggleFavorite: () => void
}) {
  const chips: ReactNode[] = []
  if (showStatus)
    chips.push(
      <Chip
        key="status"
        size="small"
      >
        {CONDITION_LABEL[instanceCondition(instance)]}
      </Chip>
    )
  if (instance.runningThreads)
    chips.push(
      <Chip
        key="running"
        size="small"
      >
        {instance.runningThreads} running
      </Chip>
    )
  if (instance.waitingThreads)
    chips.push(
      <Chip
        key="waiting"
        size="small"
        severity="warning"
      >
        {instance.waitingThreads} waiting
      </Chip>
    )
  const name = instance.name || instance.id.slice(0, 8)

  return (
    <GroupRowSC>
      <GroupRowLinkSC
        to={getWorkbenchDevboxInstanceAbsPath({
          workbenchId,
          instanceId: instance.id,
        })}
        aria-label={name}
      />
      {/* no status icon: the group's header says it (favorites say it in a chip) */}
      <RowTextSC>
        <NameSC>{name}</NameSC>
        {instance.shortSummary && (
          <SummarySC>{instance.shortSummary}</SummarySC>
        )}
      </RowTextSC>
      <GroupRowRaisedSC>
        {chips}
        <WorkbenchJobPrChip
          pullRequests={instance.pullRequests}
          fillLevel={0}
          iconOnly
        />
        {instance.user && (
          <Tooltip label={instance.user.name}>
            <AppIcon
              url={instance.user.profile ?? undefined}
              name={instance.user.name}
              size="xxxsmall"
              spacing={instance.user.profile ? 'none' : undefined}
            />
          </Tooltip>
        )}
      </GroupRowRaisedSC>
      <GroupRowDateSC>
        {formatShortAge(instance.lastActivityAt ?? instance.insertedAt)}
      </GroupRowDateSC>
      <GroupRowRaisedSC>
        <FlowFavoriteButton
          favorited={favorited}
          onToggle={onToggleFavorite}
        />
      </GroupRowRaisedSC>
    </GroupRowSC>
  )
}

// the list's scroll container. No top padding: a sticky group header pins to
// the scroll container's padded edge, so it would stop short of the top with
// rows showing above it. The first child takes the room instead, scrolling away
const PageSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  gap: theme.spacing.medium,
  minHeight: 0,
  overflow: 'auto',
  padding: `0 ${theme.spacing.large} ${theme.spacing.large}`,
  '& > :first-child': { marginTop: theme.spacing.large },
}))

// the subheader's scope chips, on the left; search, Display and New instance
// sit right
const SubheaderStartSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flex: 1,
  gap: theme.spacing.small,
  minWidth: 0,
}))

const ScopesSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexWrap: 'wrap',
  gap: theme.spacing.xsmall,
}))

const ScopeTabSC = styled.button<{ $selected: boolean }>(
  ({ theme, $selected }) => ({
    ...theme.partials.reset.button,
    ...theme.partials.text.caption,
    fontWeight: 600,
    border: theme.borders.default,
    borderRadius: theme.borderRadiuses.medium,
    padding: `${theme.spacing.xxsmall} ${theme.spacing.small}`,
    cursor: 'pointer',
    color: $selected ? theme.colors.text : theme.colors['text-light'],
    backgroundColor: $selected
      ? theme.colors['fill-zero-selected']
      : 'transparent',
    '&:hover': {
      color: theme.colors.text,
      backgroundColor: $selected
        ? theme.colors['fill-zero-selected']
        : theme.colors['fill-zero-hover'],
    },
    '&:focus-visible': { outline: theme.borders['outline-focused'] },
  })
)

const SearchSC = styled.div({ width: 280, minWidth: 160 })

const ListSC = styled.div({ display: 'flex', flexDirection: 'column' })

// the row's text, under its target so a click anywhere opens the instance
const RowTextSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flex: 1,
  gap: theme.spacing.small,
  minWidth: 0,
  pointerEvents: 'none',
}))

const NameSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2Bold,
  color: theme.colors.text,
  flexShrink: 0,
  maxWidth: '40%',
  ...TRUNCATE,
}))

const SummarySC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-light'],
  minWidth: 0,
  ...TRUNCATE,
}))
