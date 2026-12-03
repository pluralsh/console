import { ResponsiveLine } from '@nivo/line'
import { CaretDownIcon, ListBoxItem, Select } from '@pluralsh/design-system'
import { ChartTooltip } from 'components/utils/ChartTooltip'
import { useChartTheme } from 'components/utils/charts'
import { ComponentPropsWithRef, ReactNode, useState } from 'react'
import styled, { useTheme } from 'styled-components'
import { USAGE_RANGE_OPTIONS, UsageRangeOption } from '../common/workbenchUsage'

/* ---------- Section card ---------- */

export const UsageSectionSC = styled.section<{ $padding?: number }>(
  ({ theme, $padding = 24 }) => ({
    minWidth: 0,
    background: theme.colors['fill-one'],
    border: theme.borders.default,
    borderRadius: theme.borderRadiuses.large,
    padding: $padding,
    display: 'flex',
    flexDirection: 'column',
    gap: theme.spacing.medium,
  })
)

export function UsageSectionHeader({
  id,
  title,
  subtitle,
  right,
}: {
  id?: string
  title: ReactNode
  subtitle?: ReactNode
  right?: ReactNode
}) {
  const theme = useTheme()

  return (
    <div
      css={{
        display: 'flex',
        flexWrap: 'wrap',
        justifyContent: 'space-between',
        alignItems: 'flex-start',
        gap: theme.spacing.small,
      }}
    >
      <div>
        <h2
          id={id}
          css={{
            ...theme.partials.text.subtitle2,
            margin: 0,
            color: theme.colors.text,
          }}
        >
          {title}
        </h2>
        {subtitle && (
          <p
            css={{
              margin: `${theme.spacing.xxsmall} 0 0`,
              color: theme.colors['text-xlight'],
              fontSize: 13,
              lineHeight: '18px',
            }}
          >
            {subtitle}
          </p>
        )}
      </div>
      {right}
    </div>
  )
}

export const SemiSC = styled.span(({ theme }) => ({
  fontFamily: theme.fontFamilies.semi,
}))

/* ---------- Range toggle ---------- */

export function UsageRangeToggle({
  range,
  setRange,
}: {
  range: UsageRangeOption
  setRange: (range: UsageRangeOption) => void
}) {
  const theme = useTheme()

  return (
    <div
      role="group"
      aria-label="Time range"
      css={{
        display: 'flex',
        border: `1px solid ${theme.colors.grey[700]}`,
        borderRadius: theme.borderRadiuses.medium,
        overflow: 'hidden',
      }}
    >
      {USAGE_RANGE_OPTIONS.map((option, i) => {
        const on = option === range

        return (
          <button
            key={option}
            type="button"
            aria-pressed={on}
            onClick={() => setRange(option)}
            css={{
              height: 36,
              minWidth: 52,
              padding: '0 14px',
              border: 0,
              borderRight:
                i < USAGE_RANGE_OPTIONS.length - 1
                  ? `1px solid ${theme.colors.grey[700]}`
                  : 0,
              fontFamily: theme.fontFamilies.semi,
              fontSize: 14,
              cursor: 'pointer',
              background: on ? theme.colors.grey[800] : 'transparent',
              color: on ? theme.colors.grey[25] : theme.colors['text-xlight'],
              fontWeight: on ? 500 : 400,
              '&:hover': on ? {} : { background: theme.colors['fill-one'] },
              '&:focus-visible': {
                outline: theme.borders['outline-focused'],
                outlineOffset: -2,
              },
            }}
          >
            {option}
          </button>
        )
      })}
    </div>
  )
}

/* ---------- Filter menus ---------- */

const FilterTriggerSC = styled.button<{
  $active?: boolean
  $height?: number
  isOpen?: boolean
}>(({ theme, $active, $height = 38 }) => ({
  height: $height,
  padding: '0 12px',
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors.text,
  fontFamily: theme.fontFamilies.sans,
  fontSize: 14,
  letterSpacing: '0.5px',
  cursor: 'pointer',
  whiteSpace: 'nowrap',
  background: $active ? theme.colors['fill-one-selected'] : 'transparent',
  border: `1px solid ${$active ? theme.colors.grey[200] : theme.colors.grey[700]}`,
  '&:hover': { background: theme.colors['fill-one'] },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

// Select clones the trigger and passes `isOpen`; drop it before the DOM.
function FilterTrigger({
  isOpen: _isOpen,
  ...props
}: ComponentPropsWithRef<typeof FilterTriggerSC> & { isOpen?: boolean }) {
  return <FilterTriggerSC {...props} />
}

export type UsageMenuOption = {
  key: string
  label: string
  description?: string
  leftContent?: ReactNode
}

export function UsageFilterMenu({
  label,
  options,
  selectedKey,
  onChange,
  active,
  height,
  width = 220,
  placement = 'left',
}: {
  label?: string
  options: UsageMenuOption[]
  selectedKey: string
  onChange: (key: string) => void
  active?: boolean
  height?: number
  width?: number
  placement?: 'left' | 'right'
}) {
  const theme = useTheme()
  const [isOpen, setIsOpen] = useState(false)
  const current = options.find((o) => o.key === selectedKey)

  return (
    <Select
      label={label ?? current?.label}
      isOpen={isOpen}
      onOpenChange={setIsOpen}
      selectedKey={selectedKey}
      onSelectionChange={(key) => key != null && onChange(`${key}`)}
      width={width}
      placement={placement}
      triggerButton={
        <FilterTrigger
          type="button"
          $active={active}
          $height={height}
        >
          {label && (
            <span css={{ color: theme.colors['text-xlight'] }}>{label}</span>
          )}
          <span>{current?.label}</span>
          <CaretDownIcon
            size={12}
            color="icon-xlight"
          />
        </FilterTrigger>
      }
    >
      {options.map((o) => (
        <ListBoxItem
          key={o.key}
          label={o.label}
          leftContent={o.leftContent}
        />
      ))}
    </Select>
  )
}

export function ColorDot({ color }: { color: string }) {
  return (
    <span
      aria-hidden
      css={{
        width: 8,
        height: 8,
        flex: '0 0 8px',
        borderRadius: 999,
        background: color,
        display: 'inline-block',
      }}
    />
  )
}

/* ---------- Thin bar ---------- */

export function UsageBar({ share, color }: { share: number; color: string }) {
  const theme = useTheme()

  return (
    <span
      css={{
        display: 'block',
        height: 6,
        borderRadius: 3,
        background: theme.colors.grey[800],
        overflow: 'hidden',
        flex: '1 1 auto',
      }}
    >
      <span
        css={{
          display: 'block',
          height: '100%',
          borderRadius: 3,
          width: `${Math.max(0, Math.min(1, share)) * 100}%`,
          background: color,
        }}
      />
    </span>
  )
}

/* ---------- Area chart ---------- */

export type UsageChartSeries = {
  id: string
  color: string
  fillOpacity?: number
  data: Array<{ x: string; y: number }>
}

export function niceMax(v: number) {
  if (v <= 0) return 4
  const p = 10 ** Math.floor(Math.log10(v))
  const f = v / p
  const n = f <= 1 ? 1 : f <= 2 ? 2 : f <= 4 ? 4 : f <= 5 ? 5 : 10
  return Math.max(n * p, 4)
}

export function UsageAreaChart({
  series,
  max,
  formatY = (v) => `${v}`,
  formatValue = (v) => `${v}`,
  ariaLabel,
  yLabelWidth = 24,
}: {
  series: UsageChartSeries[]
  max: number
  formatY?: (v: number) => string
  formatValue?: (v: number) => string
  ariaLabel: string
  yLabelWidth?: number
}) {
  const theme = useTheme()
  const chartTheme = useChartTheme()
  const mid = max / 2
  const xs = series[0]?.data.map(({ x }) => x) ?? []
  const xTicks =
    xs.length < 3
      ? xs
      : [xs[0], xs[Math.round((xs.length - 1) / 2)], xs[xs.length - 1]]

  return (
    <div
      css={{
        background: theme.colors['fill-zero-raised'],
        border: theme.borders.default,
        borderRadius: theme.borderRadiuses.large,
        padding: '16px 16px 12px',
        display: 'flex',
        gap: theme.spacing.xsmall,
      }}
    >
      <div
        aria-hidden
        css={{
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between',
          height: 200,
          width: yLabelWidth,
          flex: `0 0 ${yLabelWidth}px`,
          fontFamily: theme.fontFamilies.semi,
          fontSize: 11,
          lineHeight: '16px',
          color: theme.colors['text-xlight'],
          textAlign: 'right',
        }}
      >
        {/* 16px labels centred on the grid lines at y=8, 100 and 192 */}
        <span>{formatY(max)}</span>
        <span>{formatY(mid)}</span>
        <span>{formatY(0)}</span>
      </div>
      <div
        role="img"
        aria-label={ariaLabel}
        css={{ flex: '1 1 auto', minWidth: 0, height: 228 }}
      >
        <ResponsiveLine
          data={series.map(({ id, data }) => ({ id, data }))}
          theme={{
            ...chartTheme,
            grid: {
              line: {
                stroke: theme.colors.border,
                strokeWidth: 1,
              },
            },
          }}
          colors={series.map((s) => s.color)}
          margin={{ top: 8, right: 0, bottom: 36, left: 0 }}
          xScale={{ type: 'point' }}
          yScale={{ type: 'linear', min: 0, max, stacked: false }}
          gridYValues={[0, mid, max]}
          enableGridX={false}
          axisLeft={null}
          axisBottom={{
            tickSize: 0,
            tickPadding: 0,
            tickValues: xTicks,
            renderTick: ({ tickIndex, value, x, y }) => (
              <g transform={`translate(${x},${y})`}>
                <text
                  dominantBaseline="central"
                  fill={theme.colors['text-xlight']}
                  style={{ ...theme.partials.text.caption, letterSpacing: 0 }}
                  textAnchor={
                    tickIndex === 0
                      ? 'start'
                      : tickIndex === xTicks.length - 1
                        ? 'end'
                        : 'middle'
                  }
                  y={24}
                >
                  {String(value)}
                </text>
              </g>
            ),
          }}
          enableArea
          areaOpacity={series[0]?.fillOpacity ?? 0.12}
          areaBaselineValue={0}
          lineWidth={1.75}
          enablePoints={false}
          curve="linear"
          useMesh
          animate={false}
          tooltip={({ point }) => (
            <ChartTooltip
              color={String(point.seriesColor)}
              label={`${point.seriesId} · ${point.data.x}`}
              value={formatValue(Number(point.data.y))}
            />
          )}
        />
      </div>
    </div>
  )
}

export function midLabel(v: number) {
  const h = v / 2
  return h % 1 ? h.toFixed(1) : String(h)
}
