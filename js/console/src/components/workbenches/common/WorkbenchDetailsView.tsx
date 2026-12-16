import {
  AgentLoadingIcon,
  Flex,
  HamburgerMenuCollapsedIcon,
  HamburgerMenuCollapseIcon,
  IconFrame,
  Tab,
  TabList,
} from '@pluralsh/design-system'
import { PAGE_TOOLBAR_HEIGHT } from 'components/layout/PageToolbar'
import { TRUNCATE } from 'components/utils/truncate'
import { isJobRunning } from 'components/workbenches/workbench/job/WorkbenchJobActivity'
import { WorkbenchJobStatus } from 'generated/graphql'
import { ReactNode, useRef, useState } from 'react'
import styled, { useTheme } from 'styled-components'
import { BoardTitleSC } from './WorkbenchBoard'

// Shared building blocks for the workbench Details views (jobs, issues,
// alerts): a selectable list on the left and detail panels on the right.

export const DETAILS_LIST_WIDTH = 350
const STATUS_GUTTER_SIZE = 10
const DETAILS_PANEL_HEADER_HEIGHT = 44
// the list's search row, level with the page toolbar beside it
export const DETAILS_TAB_STRIP_HEIGHT = PAGE_TOOLBAR_HEIGHT

type DetailsGutterStatus = 'running' | 'failed' | null

// State shared by the details views: the selected list item, falling back to
// the first item while none is selected or the selected one has left the list,
// and whether the right-most details panel is open.
export function useDetailsViewState<T extends { id: string }>(items: T[]) {
  const [selectedId, setSelectedId] = useState<string>()
  const [detailsOpen, setDetailsOpen] = useState(true)

  return {
    selected: items.find(({ id }) => id === selectedId) ?? items[0],
    setSelectedId,
    detailsOpen,
    setDetailsOpen,
  }
}

// Gutter marker for an item's workbench job.
export function getJobGutterStatus(
  status: Nullable<WorkbenchJobStatus>
): DetailsGutterStatus {
  if (status === WorkbenchJobStatus.Failed) return 'failed'
  if (isJobRunning(status)) return 'running'
  return null
}

export function DetailsListItem({
  selected,
  onSelect,
  gutter,
  title,
  subtitle,
  end,
  actions,
  nested = false,
}: {
  selected: boolean
  onSelect: () => void
  gutter?: ReactNode
  title: ReactNode
  subtitle?: ReactNode
  end?: ReactNode
  // a menu that takes the age's place while the row is hovered or focused; it
  // sits beside the row's button, as a button can't hold another
  actions?: ReactNode
  // belongs to the item above it
  nested?: boolean
}) {
  const item = (
    <ListItemSC
      type="button"
      aria-pressed={selected}
      $selected={selected}
      $nested={nested}
      onClick={onSelect}
    >
      <GutterSC>{gutter}</GutterSC>
      <ListItemTextSC>
        <ListItemTitleSC>{title}</ListItemTitleSC>
        {subtitle && <ListItemSubtitleSC>{subtitle}</ListItemSubtitleSC>}
      </ListItemTextSC>
      {end && <ListItemEndSC>{end}</ListItemEndSC>}
    </ListItemSC>
  )
  if (!actions) return item
  return (
    <ListItemWithActionsSC $selected={selected}>
      {item}
      <ListItemActionsSC>{actions}</ListItemActionsSC>
    </ListItemWithActionsSC>
  )
}

// Only running and failed items get a marker. The gutter keeps its width
// otherwise, so titles stay aligned when every item succeeded.
export function DetailsStatusGutter({
  status,
}: {
  status: DetailsGutterStatus
}) {
  if (status === 'running')
    return (
      <AgentLoadingIcon
        size={STATUS_GUTTER_SIZE - 1}
        variant="cursorEq"
      />
    )
  if (status === 'failed')
    return (
      <FailedDotSC
        role="img"
        aria-label="Failed"
      />
    )
  return null
}

export function DetailsPanelHeader({
  title,
  children,
}: {
  title: string
  children?: ReactNode
}) {
  return (
    <PanelHeaderSC>
      <PanelHeaderTitleSC>{title}</PanelHeaderTitleSC>
      {children && <PanelHeaderActionsSC>{children}</PanelHeaderActionsSC>}
    </PanelHeaderSC>
  )
}

// Hides the right-most details panel, or brings a collapsed one back.
export function DetailsPanelToggle({
  expand = false,
  label,
  onClick,
}: {
  expand?: boolean
  label: string
  onClick: () => void
}) {
  return (
    <IconFrame
      clickable
      type="tertiary"
      size="large"
      textValue={label}
      tooltip={label}
      icon={
        expand ? <HamburgerMenuCollapseIcon /> : <HamburgerMenuCollapsedIcon />
      }
      onClick={onClick}
    />
  )
}

export function DetailsErrorBanner({
  children,
  action,
}: {
  children: ReactNode
  action?: ReactNode
}) {
  return (
    <ErrorBannerSC role="alert">
      <ErrorBannerTextSC>
        <FailedDotSC
          $size={10}
          aria-hidden
        />
        <span>{children}</span>
      </ErrorBannerTextSC>
      {action}
    </ErrorBannerSC>
  )
}

// Underline tabs under a details panel header.
export function DetailsTabs<T extends string>({
  tabs,
  selected,
  onChange,
}: {
  tabs: T[]
  selected: T
  onChange: (tab: T) => void
}) {
  const theme = useTheme()
  const tabStateRef = useRef<any>(null)

  return (
    <Flex
      flexShrink={0}
      css={{ backgroundColor: theme.colors['fill-one'] }}
    >
      <TabList
        scrollable
        stateRef={tabStateRef}
        stateProps={{
          orientation: 'horizontal',
          selectedKey: selected,
          onSelectionChange: (key) => onChange(String(key) as T),
        }}
        flexShrink={0}
      >
        {tabs.map((label) => (
          <Tab
            key={label}
            textValue={label}
          >
            {label}
          </Tab>
        ))}
      </TabList>
      <Flex
        flex={1}
        css={{ borderBottom: theme.borders.hairline }}
      />
    </Flex>
  )
}

// Caption label over a value, for the summary fields in details panels, the
// issue card and the alert quick view.
export function DetailsField({
  label,
  valueSize = 'body2',
  children,
}: {
  label: string
  valueSize?: 'body2' | 'caption'
  children: ReactNode
}) {
  return (
    <FieldSC>
      <FieldLabelSC>{label}</FieldLabelSC>
      <FieldValueSC $size={valueSize}>{children}</FieldValueSC>
    </FieldSC>
  )
}

// Clickable row linking out (pull requests, issues).
export const DetailsLinkRowSC = styled.a(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: '0.625rem',
  borderRadius: theme.borderRadiuses.medium,
  textDecoration: 'none',
  '&:hover': { backgroundColor: theme.colors['fill-zero-hover'] },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

// Muted single-line caption, e.g. "updated 3 hours ago" or a card's age.
export const DetailsCaptionSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  whiteSpace: 'nowrap',
}))

export const DetailsListAgeSC = styled.span({
  width: '4ch',
  textAlign: 'left',
  fontVariantNumeric: 'tabular-nums',
  flexShrink: 0,
  whiteSpace: 'nowrap',
})

// Details panels next to the list, which is rendered as the page sidebar.
export const DetailsLayoutSC = styled.div<{ $panelCount: number }>(
  ({ theme, $panelCount }) => ({
    display: 'grid',
    gridTemplateColumns: `repeat(${$panelCount}, minmax(0, 1fr))`,
    flex: 1,
    minHeight: 0,
    borderTop: theme.borders.default,
  })
)

// Full-height list column, rendered as the workbench page sidebar, so its
// search row lines up with the tab strip.
export const DetailsListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  alignSelf: 'stretch',
  width: DETAILS_LIST_WIDTH,
  height: '100%',
  minHeight: 0,
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
}))

export const DetailsListSearchSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  flexShrink: 0,
  height: DETAILS_TAB_STRIP_HEIGHT,
  padding: `0 ${theme.spacing.medium}`,
  borderBottom: theme.borders.hairline,
  '& > *': { flex: 1, minWidth: 0 },
}))

export const DetailsListItemsSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
  overflowX: 'hidden',
})

export const DetailsColumnSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
  minHeight: 0,
  borderRight: theme.borders.default,
  '&:last-child': { borderRight: 'none' },
}))

export const DetailsTabBodySC = styled.div(({ theme }) => ({
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
  padding: theme.spacing.medium,
}))

// Leading icon (fixed size) followed by truncated text, for list titles.
export const DetailsIconTitleSC = styled.span(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  minWidth: 0,
  '& > :first-child': { flexShrink: 0 },
  '& > :last-child': TRUNCATE,
}))

export const DetailsPanelBodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
  padding: theme.spacing.medium,
  backgroundColor:
    theme.mode === 'light'
      ? theme.colors['page-background']
      : theme.colors['fill-accent'],
}))

// Mono title at the top of a details panel body.
export const DetailsTitleSC = styled(BoardTitleSC)(({ theme }) => ({
  ...TRUNCATE,
  paddingTop: theme.spacing.small,
}))

export const DetailsLinkSC = styled.span(({ theme }) => ({
  color: theme.colors['text-primary-accent'],
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
}))

const ListItemSC = styled.button<{ $selected: boolean; $nested: boolean }>(
  ({ theme, $selected, $nested }) => ({
    all: 'unset',
    boxSizing: 'border-box',
    display: 'flex',
    alignItems: 'center',
    gap: theme.spacing.small,
    width: '100%',
    padding: `${theme.spacing.small} ${theme.spacing.large} ${theme.spacing.small} ${$nested ? theme.spacing.xlarge : theme.spacing.small}`,
    cursor: 'pointer',
    // matches PageSidebarNav's active item, as in the stacks sidebar
    backgroundColor: $selected ? theme.colors['fill-zero-selected'] : undefined,
    '&:hover': {
      backgroundColor: $selected
        ? theme.colors['fill-zero-selected']
        : theme.colors['fill-zero-hover'],
    },
    '&:focus-visible': {
      outline: theme.borders['outline-focused'],
      outlineOffset: -1,
    },
  })
)

const ListItemActionsSC = styled.div(({ theme }) => ({
  position: 'absolute',
  top: 0,
  bottom: 0,
  right: theme.spacing.medium,
  display: 'flex',
  alignItems: 'center',
  opacity: 0,
}))

const ListItemWithActionsSC = styled.div<{ $selected: boolean }>(
  ({ theme, $selected }) => {
    const shown = {
      [`${ListItemActionsSC}`]: { opacity: 1 },
      [`${DetailsListAgeSC}`]: { visibility: 'hidden' as const },
    }
    return {
      position: 'relative',
      '&:hover': {
        ...shown,
        // the row stays lit while the pointer is on its menu
        [`${ListItemSC}`]: {
          backgroundColor: $selected
            ? theme.colors['fill-zero-selected']
            : theme.colors['fill-zero-hover'],
        },
      },
      '&:has(:focus-visible)': shown,
      // the open menu takes the focus and the pointer elsewhere
      '&:has([aria-expanded="true"])': shown,
      // nothing to hover with on a touch screen
      '@media (hover: none)': shown,
    }
  }
)

const GutterSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  width: STATUS_GUTTER_SIZE,
})

const ListItemTextSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'center',
  gap: theme.spacing.xxsmall,
  flex: 1,
  minWidth: 0,
  // title + subtitle height, so single-line rows keep the same height
  minHeight: 42,
}))

const ListItemTitleSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2LooseLineHeight,
  ...TRUNCATE,
  color: theme.colors['text-light'],
}))

const ListItemSubtitleSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  color: theme.colors['text-xlight'],
}))

const ListItemEndSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flexShrink: 0,
  color: theme.colors['text-xlight'],
}))

const PanelHeaderSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: theme.spacing.small,
  flexShrink: 0,
  minHeight: DETAILS_PANEL_HEADER_HEIGHT,
  padding: `0 ${theme.spacing.medium}`,
  borderBottom: theme.borders.default,
  backgroundColor: theme.colors['fill-one'],
}))

const PanelHeaderTitleSC = styled.span(({ theme }) => ({
  ...theme.partials.text.overline,
  color: theme.colors['text-xlight'],
}))

const PanelHeaderActionsSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  color: theme.colors['text-xlight'],
}))

const FieldSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'flex-start',
  gap: theme.spacing.xxsmall,
  minWidth: 0,
}))

const FieldLabelSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  whiteSpace: 'nowrap',
}))

const FieldValueSC = styled.div<{ $size: 'body2' | 'caption' }>(
  ({ theme, $size }) => ({
    ...theme.partials.text[$size],
    display: 'flex',
    alignItems: 'center',
    minWidth: 0,
    color: theme.colors.text,
    wordBreak: 'break-word',
  })
)

const FailedDotSC = styled.span<{ $size?: number }>(({ theme, $size = 6 }) => ({
  display: 'inline-block',
  flexShrink: 0,
  width: $size,
  height: $size,
  borderRadius: '50%',
  backgroundColor: theme.colors['icon-danger'],
}))

const ErrorBannerSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: theme.spacing.xsmall,
  borderRadius: theme.borderRadiuses.medium,
  border: `0.75px solid ${theme.mode === 'light' ? theme.colors.red[200] : theme.colors.red[800]}`,
  backgroundColor:
    theme.mode === 'light' ? theme.colors.red[50] : theme.colors.red[900],
  color: theme.colors.text,
  flexShrink: 0,
}))

const ErrorBannerTextSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flex: 1,
  minWidth: 0,
}))
