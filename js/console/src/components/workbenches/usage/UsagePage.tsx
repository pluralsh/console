import {
  Button,
  DownloadIcon,
  TerminalIcon,
  WorkbenchIcon,
} from '@pluralsh/design-system'
import { useCallback, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { CaptionP } from 'components/utils/typography/Text'
import styled, { useTheme } from 'styled-components'
import { UsageRangeOption } from '../common/workbenchUsage'
import { WorkbenchUsageView } from '../WorkbenchesUsage'
import {
  DevboxFilterControls,
  DevboxUsage,
  devboxScopeParts,
  fmtDay,
  useDevboxFilters,
} from './DevboxUsage'
import { UsageContainerSC, UsageFilterMenu, UsageRangeToggle } from './UsageUi'

type UsageView = 'workbench' | 'devbox'

const VIEWS: Record<
  UsageView,
  { label: string; hint: string; subtitle: string }
> = {
  workbench: {
    label: 'Workbench usage',
    hint: 'Tokens and cost across all workbenches',
    subtitle: 'Token consumption and estimated cost across all workbenches.',
  },
  devbox: {
    label: 'Devbox usage',
    hint: 'PRs, merge rate and hours saved by devbox agents',
    subtitle:
      'What agents shipped from devboxes, what it cost, and the time it saved.',
  },
}

export function WorkbenchesUsage() {
  const theme = useTheme()
  const [params, setParams] = useSearchParams()
  const view: UsageView =
    params.get('view') === 'devbox' ? 'devbox' : 'workbench'
  const [range, setRange] = useState<UsageRangeOption>('1M')
  const { filters, setFilters } = useDevboxFilters()
  const [exporter, setExporterState] = useState<() => void>()
  const setExporter = useCallback(
    (fn: (() => void) | undefined) => setExporterState(() => fn),
    []
  )

  const setView = (next: UsageView) =>
    setParams(
      (prev) => {
        const p = new URLSearchParams(prev)
        if (next === 'workbench') p.delete('view')
        else p.set('view', next)
        return p
      },
      { replace: true }
    )

  const scope =
    view === 'devbox'
      ? [devboxRangeText(range), ...devboxScopeParts(filters)]
      : [workbenchRangeText(range)]

  return (
    <UsageContainerSC>
      <PinnedHeaderSC>
        {/* Page header: view switcher */}
        {/* One line when there's room; the subtitle wraps under the switcher when not */}
        <div
          css={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            columnGap: theme.spacing.medium,
            rowGap: theme.spacing.xsmall,
            minWidth: 0,
          }}
        >
          <h1 css={{ margin: 0, fontSize: 0, lineHeight: 0, flex: '0 0 auto' }}>
            <ViewSwitcher
              view={view}
              setView={setView}
            />
          </h1>
          <p
            css={{
              ...theme.partials.text.body1,
              margin: 0,
              flex: '1 1 320px',
              minWidth: 0,
              color: theme.colors['text-light'],
            }}
          >
            {VIEWS[view].subtitle}
          </p>
        </div>

        {/* Filter row */}
        <div
          role="toolbar"
          aria-label="Filters"
          css={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: theme.spacing.small,
            paddingBottom: theme.spacing.xxsmall,
          }}
        >
          <div
            css={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              gap: theme.spacing.xsmall,
            }}
          >
            <UsageRangeToggle
              range={range}
              setRange={setRange}
            />
            {view === 'devbox' && (
              <span
                aria-hidden
                css={{
                  width: 1,
                  height: theme.spacing.large,
                  background: theme.colors.border,
                  margin: `0 ${theme.spacing.xxsmall}`,
                }}
              />
            )}
            {view === 'devbox' && (
              <DevboxFilterControls
                filters={filters}
                setFilters={setFilters}
              />
            )}
          </div>
          <div
            css={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              gap: theme.spacing.small,
              minWidth: 0,
            }}
          >
            <CaptionP $color="text-xlight">
              Showing {scope.join(' · ')}
            </CaptionP>
            <Button
              secondary
              small
              startIcon={<DownloadIcon />}
              disabled={!exporter}
              onClick={() => exporter?.()}
            >
              Export CSV
            </Button>
          </div>
        </div>
      </PinnedHeaderSC>

      {view === 'devbox' ? (
        <DevboxUsage
          range={range}
          filters={filters}
          setExporter={setExporter}
        />
      ) : (
        <WorkbenchUsageView
          range={range}
          setExporter={setExporter}
        />
      )}
    </UsageContainerSC>
  )
}

// The workbench usage query looks further back than the toggle label and
// buckets by the period: keep in sync with lookback_window in
// lib/console/schema/base.ex.
const WORKBENCH_WINDOWS: Record<
  UsageRangeOption,
  { days?: number; months?: number; bucket: string }
> = {
  '1D': { days: 14, bucket: 'daily' },
  '1W': { months: 2, bucket: 'weekly' },
  '1M': { months: 6, bucket: 'monthly' },
}

function workbenchRangeText(range: UsageRangeOption) {
  const { days, months, bucket } = WORKBENCH_WINDOWS[range]
  const end = new Date()
  const start = new Date(end)
  if (days) start.setDate(end.getDate() - days)
  if (months) start.setMonth(end.getMonth() - months)
  return `${fmtDay(start)} to ${fmtDay(end)}, ${bucket}`
}

// Devbox data is mocked over exact 1/7/30-day windows (devboxUsageMock)
function devboxRangeText(range: UsageRangeOption) {
  const end = new Date()
  if (range === '1D') return fmtDay(end)
  const start = new Date(end)
  start.setDate(end.getDate() - (range === '1W' ? 6 : 29))
  return `${fmtDay(start)} to ${fmtDay(end)}`
}

function ViewSwitcher({
  view,
  setView,
}: {
  view: UsageView
  setView: (view: UsageView) => void
}) {
  const Icon = view === 'devbox' ? TerminalIcon : WorkbenchIcon

  return (
    <UsageFilterMenu
      width={320}
      selectedKey={view}
      onChange={(key) => setView(key as UsageView)}
      options={(Object.keys(VIEWS) as UsageView[]).map((key) => ({
        key,
        label: VIEWS[key].label,
        description: VIEWS[key].hint,
      }))}
      triggerLeftContent={<Icon size={14} />}
    />
  )
}

// Header + filters stay pinned while the dashboard scrolls under them. The
// negative top margin and matching padding cover the scroll container's 24px
// top padding so content can't show above them. A styled component rather
// than a css prop: the css-prop transform drops `theme` from the computed
// media-query key, which threw "theme is not defined" at render.
const PinnedHeaderSC = styled.div(({ theme }) => ({
  position: 'sticky',
  top: `-${theme.spacing.large}`,
  zIndex: 2,
  marginTop: `-${theme.spacing.large}`,
  paddingTop: theme.spacing.large,
  paddingBottom: theme.spacing.medium,
  marginBottom: `-${theme.spacing.medium}`,
  // same as the console shell behind the page (ConsoleRoutesSC)
  background:
    theme.mode === 'light'
      ? theme.colors['page-background']
      : theme.colors['fill-zero'],
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.large,
  // below desktopSmall the wrapped filters get tall; let them scroll away
  [`@container (max-width: ${theme.breakpoints.desktopSmall}px)`]: {
    position: 'static',
  },
}))
