import {
  Button,
  CaretDownIcon,
  DownloadIcon,
  ListBoxItem,
  Select,
  TerminalIcon,
  WorkbenchIcon,
} from '@pluralsh/design-system'
import { ComponentPropsWithRef, useCallback, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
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
import { UsageRangeToggle } from './UsageUi'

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

  const scope = [
    rangeText(range),
    ...(view === 'devbox' ? devboxScopeParts(filters) : []),
  ]

  return (
    <div
      css={{
        display: 'flex',
        flexDirection: 'column',
        gap: theme.spacing.large,
        paddingTop: theme.spacing.xsmall,
      }}
    >
      {/* Page header: view switcher */}
      <div
        css={{ display: 'flex', flexDirection: 'column', gap: 8, minWidth: 0 }}
      >
        <h1 css={{ margin: 0, fontSize: 0, lineHeight: 0 }}>
          <ViewSwitcher
            view={view}
            setView={setView}
          />
        </h1>
        <p
          css={{
            ...theme.partials.text.body1,
            margin: 0,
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
            <DevboxFilterControls
              filters={filters}
              setFilters={setFilters}
            />
          )}
        </div>
        <div
          css={{
            display: 'flex',
            alignItems: 'center',
            gap: theme.spacing.small,
          }}
        >
          <span css={{ fontSize: 13, color: theme.colors['text-xlight'] }}>
            Showing {scope.join(' · ')}
          </span>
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
    </div>
  )
}

function rangeText(range: UsageRangeOption) {
  const end = new Date()
  if (range === '1D') return fmtDay(end)
  const start = new Date(end)
  start.setDate(end.getDate() - (range === '1W' ? 6 : 29))
  return `${fmtDay(start)} to ${fmtDay(end)}`
}

const ViewTriggerSC = styled.button(({ theme }) => ({
  height: 44,
  padding: '0 12px 0 10px',
  marginLeft: -10,
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  background: 'transparent',
  border: `1px solid ${theme.colors.grey[700]}`,
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors.text,
  ...theme.partials.text.title2,
  letterSpacing: '-0.25px',
  cursor: 'pointer',
  '&:hover': { background: theme.colors['fill-one'] },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

function ViewTrigger({
  isOpen: _isOpen,
  ...props
}: ComponentPropsWithRef<typeof ViewTriggerSC> & { isOpen?: boolean }) {
  return <ViewTriggerSC {...props} />
}

function ViewSwitcher({
  view,
  setView,
}: {
  view: UsageView
  setView: (view: UsageView) => void
}) {
  const [isOpen, setIsOpen] = useState(false)
  const Icon = view === 'devbox' ? TerminalIcon : WorkbenchIcon

  return (
    <Select
      label="Usage source"
      isOpen={isOpen}
      onOpenChange={setIsOpen}
      selectedKey={view}
      onSelectionChange={(key) => key && setView(key as UsageView)}
      width={320}
      placement="left"
      triggerButton={
        <ViewTrigger type="button">
          <Icon
            size={20}
            color="icon-light"
          />
          {VIEWS[view].label}
          <CaretDownIcon
            size={14}
            color="icon-xlight"
          />
        </ViewTrigger>
      }
    >
      {(Object.keys(VIEWS) as UsageView[]).map((key) => (
        <ListBoxItem
          key={key}
          label={VIEWS[key].label}
          description={VIEWS[key].hint}
        />
      ))}
    </Select>
  )
}
