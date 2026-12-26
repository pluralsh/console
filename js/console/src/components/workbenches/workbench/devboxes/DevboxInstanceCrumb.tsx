import {
  FloatingFocusManager,
  FloatingPortal,
  useDismiss,
  useInteractions,
} from '@floating-ui/react'
import {
  AppIcon,
  Card,
  SearchIcon,
  StarIcon,
  Tooltip,
  useFloatingDropdown,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { FlowFavoriteButton } from 'components/flows/FlowFavoriteButton'
import { CrumbTriggerButton } from 'components/layout/CrumbSelect'
import { TRUNCATE } from 'components/utils/truncate'
import { Collapse } from 'components/workbenches/common/Collapse'
import {
  QuietGroupHeader,
  QuietGroupSC,
} from 'components/workbenches/common/QuietGroupHeader'
import {
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
  useDevboxInstanceQuery,
  useWorkbenchDevboxInstancesQuery,
} from 'generated/graphql'
import { KeyboardEvent, useRef, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import {
  getWorkbenchDevboxesAbsPath,
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchDevboxStartAbsPath,
} from 'routes/workbenchesRoutesConsts'
import styled, { useTheme } from 'styled-components'
import { fromNow } from 'utils/datetime'
import { mapExistingNodes } from 'utils/graphql'
import { DevboxInstanceStatusIcon } from './DevboxInstanceStatusIcon'
import {
  devboxSwitcherGroups,
  DevboxSwitcherGroupKey,
  matchesDevboxSearch,
  switcherRowShowsStatus,
  useDevboxFavorites,
} from './devboxInstanceScopes'
import { useDevboxWorkbenchDeltas } from './useDevboxWorkbenchDeltas'

const PAGE_SIZE = 100
const DROPDOWN_WIDTH = 400
// a status group's icon: the status's own, as its instances show it
const GROUP_ICON_STATUS: Partial<
  Record<DevboxSwitcherGroupKey, DevboxInstanceStatus>
> = {
  running: DevboxInstanceStatus.Running,
  suspended: DevboxInstanceStatus.Suspended,
  starting: DevboxInstanceStatus.Pending,
  ended: DevboxInstanceStatus.Completed,
}

const nameOf = (i: Pick<DevboxInstanceTinyFragment, 'id' | 'name'>) =>
  i.name || i.id.slice(0, 8)

// The instance's breadcrumb: its name and liveness, opening a searchable
// switcher of the workbench's instances: favorites, then by status (running,
// starting, suspended, ended), each group foldable
export function DevboxInstanceCrumb({
  workbenchId,
  instanceId,
}: {
  workbenchId: string
  instanceId: string
}) {
  const theme = useTheme()
  const ref = useRef<HTMLButtonElement>(null)
  const [open, setOpen] = useState(false)
  const { floating, triggerRef } = useFloatingDropdown({
    triggerRef: ref,
    placement: 'left',
    width: DROPDOWN_WIDTH,
    minWidth: DROPDOWN_WIDTH,
    minHeight: 0,
    maxHeight: 520,
    sizeToContent: true,
    open,
    onOpenChange: setOpen,
  })
  const {
    refs: { setFloating },
    strategy,
    x,
    y,
  } = floating
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useDismiss(floating.context),
  ])
  const { data: currentData } = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const current = currentData?.devboxInstance

  if (!current) return null

  return (
    <>
      <CrumbTriggerButton
        ref={triggerRef}
        aria-haspopup="dialog"
        aria-expanded={open}
        label={
          <LabelSC>
            <DevboxInstanceStatusIcon
              instance={current}
              size={12}
            />
            {nameOf(current)}
          </LabelSC>
        }
        {...getReferenceProps({ onClick: () => setOpen(!open) })}
      />
      {open && (
        <FloatingPortal id={theme.portals.default.id}>
          <FloatingFocusManager
            context={floating.context}
            modal={false}
          >
            <PanelSC
              ref={setFloating}
              role="dialog"
              aria-label="Switch devbox instance"
              fillLevel={1}
              style={{
                position: strategy,
                left: x ?? 0,
                top: y ?? 0,
              }}
              {...getFloatingProps()}
            >
              <DevboxSwitcher
                workbenchId={workbenchId}
                current={current}
                onClose={() => setOpen(false)}
              />
            </PanelSC>
          </FloatingFocusManager>
        </FloatingPortal>
      )}
    </>
  )
}

// mounted while open, so its query and search start fresh each time
export function DevboxSwitcher({
  workbenchId,
  current,
  onClose,
}: {
  workbenchId: string
  current: DevboxInstanceTinyFragment
  onClose: () => void
}) {
  const navigate = useNavigate()
  const { me } = useLogin()
  const [search, setSearch] = useState('')
  const [folded, setFolded] = useState<DevboxSwitcherGroupKey[]>([])
  const { favoriteIds, toggleFavorite } = useDevboxFavorites()
  const { data, refetch } = useWorkbenchDevboxInstancesQuery({
    variables: { id: workbenchId, first: PAGE_SIZE },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  useDevboxWorkbenchDeltas(workbenchId, { onInstanceListChange: refetch })
  const connection = data?.workbench?.devboxInstances
  const listed = mapExistingNodes(connection)
  // an ended instance opened by link is listed too, though ended ones aren't
  const instances = listed.some((i) => i.id === current.id)
    ? listed
    : [...listed, current]
  const matches = instances.filter((i) => matchesDevboxSearch(i, search))
  const groups = devboxSwitcherGroups(matches, favoriteIds)
  const pathOf = (id: string) =>
    getWorkbenchDevboxInstanceAbsPath({ workbenchId, instanceId: id })
  const open = (path: string) => {
    onClose()
    navigate(path)
  }
  const onSearchKeyDown = (e: KeyboardEvent<HTMLInputElement>) => {
    const first = groups.find((g) => !folded.includes(g.key))?.instances[0]
    if (e.key === 'Enter' && first) open(pathOf(first.id))
  }

  return (
    <>
      <SearchSC>
        <SearchIcon
          size={14}
          color="icon-xlight"
        />
        <SearchInputSC
          autoFocus
          aria-label="Find an instance"
          placeholder="Find by name, work or person"
          value={search}
          onChange={(e) => setSearch(e.currentTarget.value)}
          onKeyDown={onSearchKeyDown}
        />
      </SearchSC>
      <BodySC>
        {groups.length === 0 ? (
          <EmptySC>
            {search ? 'No instances match' : 'No live instances'}
          </EmptySC>
        ) : (
          groups.map((group) => {
            const isOpen = !folded.includes(group.key)
            return (
              <QuietGroupSC key={group.key}>
                <QuietGroupHeader
                  label={group.label}
                  count={group.instances.length}
                  icon={groupIcon(group.key)}
                  open={isOpen}
                  onToggle={() =>
                    setFolded((keys) =>
                      isOpen
                        ? [...keys, group.key]
                        : keys.filter((k) => k !== group.key)
                    )
                  }
                />
                <Collapse open={isOpen}>
                  {group.instances.map((instance) => (
                    <SwitcherRow
                      key={instance.id}
                      instance={instance}
                      to={pathOf(instance.id)}
                      current={instance.id === current.id}
                      showStatus={switcherRowShowsStatus(group.key, instance)}
                      // who started it, unless it's the viewer
                      showUser={!!instance.user && instance.user.id !== me?.id}
                      favorited={favoriteIds.includes(instance.id)}
                      onToggleFavorite={() => toggleFavorite(instance.id)}
                      onOpen={onClose}
                    />
                  ))}
                </Collapse>
              </QuietGroupSC>
            )
          })
        )}
      </BodySC>
      <FooterSC>
        <FooterButtonSC
          type="button"
          onClick={() => open(getWorkbenchDevboxesAbsPath(workbenchId))}
        >
          See all {instances.length}
          {connection?.pageInfo?.hasNextPage ? '+' : ''} instances
        </FooterButtonSC>
        <FooterButtonSC
          type="button"
          onClick={() => open(getWorkbenchDevboxStartAbsPath({ workbenchId }))}
        >
          New instance
        </FooterButtonSC>
      </FooterSC>
    </>
  )
}

function groupIcon(key: DevboxSwitcherGroupKey) {
  const status = GROUP_ICON_STATUS[key]
  return key === 'favorites' ? (
    <StarIcon color="icon-warning" />
  ) : status ? (
    <DevboxInstanceStatusIcon
      instance={{ status, statusReason: null, foregroundState: null }}
      size={12}
    />
  ) : undefined
}

export function SwitcherRow({
  instance,
  to,
  current,
  showStatus,
  showUser,
  favorited,
  onToggleFavorite,
  onOpen,
}: {
  instance: DevboxInstanceTinyFragment
  to: string
  current: boolean
  // the group header shows the state of most rows, so only the others repeat it
  showStatus: boolean
  showUser: boolean
  favorited: boolean
  onToggleFavorite: () => void
  onOpen: () => void
}) {
  const name = nameOf(instance)
  return (
    <RowSC $current={current}>
      <RowLinkSC
        to={to}
        aria-label={name}
        aria-current={current ? 'page' : undefined}
        title={
          instance.lastActivityAt
            ? `${name} · ${fromNow(instance.lastActivityAt)}`
            : name
        }
        onClick={onOpen}
      />
      <RowTextSC>
        <RowNameSC>{name}</RowNameSC>
        {instance.shortSummary && (
          <RowSummarySC>{instance.shortSummary}</RowSummarySC>
        )}
      </RowTextSC>
      {showStatus && (
        // raised for its tooltip, so it links too, or a click on it would do
        // nothing. The row's link already takes keyboard focus
        <RaisedSC
          as={Link}
          to={to}
          tabIndex={-1}
          aria-hidden
          onClick={onOpen}
        >
          <DevboxInstanceStatusIcon
            instance={instance}
            size={12}
          />
        </RaisedSC>
      )}
      {showUser && instance.user && (
        <RaisedSC>
          <Tooltip
            placement="top"
            label={instance.user.name}
          >
            <AppIcon
              url={instance.user.profile ?? undefined}
              name={instance.user.name}
              size="xxxsmall"
              spacing={instance.user.profile ? 'none' : undefined}
            />
          </Tooltip>
        </RaisedSC>
      )}
      <RaisedSC>
        <FlowFavoriteButton
          favorited={favorited}
          onToggle={onToggleFavorite}
        />
      </RaisedSC>
    </RowSC>
  )
}

const LabelSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  display: 'inline-flex',
  gap: theme.spacing.xxsmall,
}))

const PanelSC = styled(Card)(({ theme }) => ({
  boxShadow: theme.boxShadows.moderate,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  overflow: 'hidden',
  zIndex: theme.zIndexes.selectPopover,
}))

const SearchSC = styled.label(({ theme }) => ({
  alignItems: 'center',
  borderBottom: theme.borders.default,
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.small,
  padding: `${theme.spacing.small} ${theme.spacing.medium}`,
}))

const SearchInputSC = styled.input(({ theme }) => ({
  ...theme.partials.text.body2,
  background: 'none',
  border: 'none',
  color: theme.colors.text,
  flex: 1,
  minWidth: 0,
  outline: 'none',
  padding: 0,
  '&::placeholder': { color: theme.colors['text-xlight'] },
}))

const BodySC = styled.div(({ theme }) => ({
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
  paddingBottom: theme.spacing.xsmall,
}))

const EmptySC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
  padding: theme.spacing.medium,
}))

const RowSC = styled.div<{ $current: boolean }>(({ theme, $current }) => ({
  alignItems: 'center',
  backgroundColor: $current ? theme.colors['fill-two-selected'] : undefined,
  display: 'flex',
  gap: theme.spacing.small,
  // names line up with the group header's label, past its 12px icon
  padding: `${theme.spacing.xsmall} ${theme.spacing.small} ${theme.spacing.xsmall} calc(${theme.spacing.medium} + 12px + ${theme.spacing.xsmall})`,
  position: 'relative',
  '&:hover': { backgroundColor: theme.colors['fill-two-hover'] },
}))

const RowLinkSC = styled(Link)(({ theme }) => ({
  inset: 0,
  position: 'absolute',
  '&:focus-visible': {
    outline: theme.borders['outline-focused'],
    outlineOffset: -1,
  },
}))

const RowTextSC = styled.span({
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  minWidth: 0,
  pointerEvents: 'none',
})

const RowNameSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2,
  ...TRUNCATE,
  color: theme.colors.text,
}))

const RowSummarySC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  color: theme.colors['text-xlight'],
}))

// above the row's link, so the avatar's tooltip and the star work
const RaisedSC = styled.span({
  display: 'flex',
  flexShrink: 0,
  position: 'relative',
})

const FooterSC = styled.div(({ theme }) => ({
  borderTop: theme.borders.default,
  display: 'grid',
  flexShrink: 0,
  gridTemplateColumns: '1fr 1fr',
  '& > * + *': { borderLeft: theme.borders.default },
}))

const FooterButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.body2,
  color: theme.colors['text-primary-accent'],
  cursor: 'pointer',
  padding: theme.spacing.small,
  textAlign: 'center',
  '&:hover': { backgroundColor: theme.colors['fill-two-hover'] },
  '&:focus-visible': {
    outline: theme.borders['outline-focused'],
    outlineOffset: -1,
  },
}))
