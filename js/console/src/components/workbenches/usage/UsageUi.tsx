import { ResponsiveLine } from '@nivo/line'
import {
  Card,
  ListBoxItem,
  ProgressBar,
  Select,
  SelectButton,
} from '@pluralsh/design-system'
import { ButtonGroup } from 'components/utils/ButtonGroup'
import { ChartTooltip } from 'components/utils/ChartTooltip'
import { useChartTheme } from 'components/utils/charts'
import { CaptionP } from 'components/utils/typography/Text'
import { ReactNode, useState } from 'react'
import { useTheme } from 'styled-components'
import { USAGE_RANGE_OPTIONS, UsageRangeOption } from '../common/workbenchUsage'

/* ---------- Range toggle ---------- */

export function UsageRangeToggle({
  range,
  setRange,
}: {
  range: UsageRangeOption
  setRange: (range: UsageRangeOption) => void
}) {
  return (
    // fill level 1: at level 0 the selected fill (fill-zero-selected) matches
    // the page background and the selection disappears
    <ButtonGroup
      fillLevel={1}
      size="small"
      directory={USAGE_RANGE_OPTIONS.map((option) => ({
        path: option,
        label: option,
      }))}
      tab={range}
      onClick={(key) => setRange(key as UsageRangeOption)}
    />
  )
}

/* ---------- Filter menus ---------- */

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
  width = 220,
  placement = 'left',
  triggerLeftContent,
}: {
  label?: string
  triggerLeftContent?: ReactNode
  options: UsageMenuOption[]
  selectedKey: string
  onChange: (key: string) => void
  width?: number
  placement?: 'left' | 'right'
}) {
  const [isOpen, setIsOpen] = useState(false)
  const current = options.find((o) => o.key === selectedKey)

  return (
    <div css={{ display: 'inline-block', flex: '0 0 auto' }}>
      <Select
        label={label ?? current?.label}
        isOpen={isOpen}
        onOpenChange={setIsOpen}
        selectedKey={selectedKey}
        onSelectionChange={(key) => key != null && onChange(`${key}`)}
        width={width}
        placement={placement}
        triggerButton={
          <SelectButton
            size="small"
            titleContent={label}
            leftContent={triggerLeftContent ?? current?.leftContent}
            css={{ whiteSpace: 'nowrap' }}
          >
            {current?.label}
          </SelectButton>
        }
      >
        {options.map((o) => (
          <ListBoxItem
            key={o.key}
            label={o.label}
            description={o.description}
            leftContent={o.leftContent}
          />
        ))}
      </Select>
    </div>
  )
}

/* ---------- Meter list (same pattern as "Usage by workbench") ---------- */

export function UsageMeterList({
  rows,
}: {
  rows: Array<{
    key: string
    label: ReactNode
    value: ReactNode
    share: number
    color: string
  }>
}) {
  const theme = useTheme()

  return (
    <div
      css={{
        display: 'flex',
        flexDirection: 'column',
        gap: theme.spacing.medium,
      }}
    >
      {rows.map((row) => (
        <div
          key={row.key}
          css={{
            display: 'grid',
            gridTemplateColumns: 'minmax(0, 1fr) auto',
            gap: theme.spacing.small,
          }}
        >
          <CaptionP
            $color="text-light"
            css={{
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {row.label}
          </CaptionP>
          <CaptionP $color="text">{row.value}</CaptionP>
          <ProgressBar
            css={{ gridColumn: '1 / -1', marginTop: 0 }}
            height={theme.spacingPx.xxsmall + theme.spacingPx.xxxsmall}
            mode="determinate"
            progress={Math.max(0, Math.min(1, row.share))}
            progressColor={row.color}
            completeColor={row.color}
          />
        </div>
      ))}
    </div>
  )
}

/* ---------- Chart card (same pattern as the workbench line charts) ---------- */

export type UsageChartSeries = {
  id: string
  color: string
  data: Array<{ x: string; y: number }>
}

export function UsageChartCard({
  title,
  value,
  series,
  formatValue = String,
  ariaLabel,
}: {
  title: string
  value: ReactNode
  series: UsageChartSeries[]
  formatValue?: (v: number) => string
  ariaLabel: string
}) {
  const theme = useTheme()
  const chartTheme = useChartTheme()
  const xs = series[0]?.data.map(({ x }) => x) ?? []
  const xTicks = xs.length <= 1 ? xs : [xs[0], xs[xs.length - 1]]
  const hasData = series.some((s) => s.data.some(({ y }) => y > 0))

  return (
    <Card
      css={{
        border: theme.borders.default,
        backgroundColor: theme.colors['fill-accent'],
        display: 'flex',
        flexDirection: 'column',
        gap: theme.spacing.medium,
        minHeight: theme.spacingPx.xxxxxlarge * 2,
        padding: theme.spacing.large,
        minWidth: 0,
      }}
    >
      <div>
        <CaptionP $color="text-xlight">{title}</CaptionP>
        <div
          css={{ ...theme.partials.text.body2Bold, color: theme.colors.text }}
        >
          {value}
        </div>
      </div>
      <div
        role="img"
        aria-label={ariaLabel}
        css={{ height: theme.spacingPx.xxxxxlarge + theme.spacingPx.xxlarge }}
      >
        {hasData ? (
          <ResponsiveLine
            data={series.map(({ id, data }) => ({ id, data }))}
            animate
            theme={chartTheme}
            colors={series.map((s) => s.color)}
            margin={{
              top: theme.spacingPx.xsmall,
              right: theme.spacingPx.xsmall,
              bottom: theme.spacingPx.large,
              left: theme.spacingPx.xsmall,
            }}
            xScale={{ type: 'point' }}
            yScale={{ type: 'linear', min: 0, max: 'auto', stacked: false }}
            axisLeft={null}
            axisBottom={{
              tickSize: 0,
              tickPadding: theme.spacingPx.xsmall,
              tickValues: xTicks,
              renderTick: ({ tickIndex, value, x, y }) => (
                <g transform={`translate(${x},${y})`}>
                  <text
                    dominantBaseline="central"
                    fill={theme.colors['text-input-disabled']}
                    style={theme.partials.text.caption}
                    textAnchor={tickIndex === 0 ? 'start' : 'end'}
                    x={-4}
                    y={theme.spacingPx.medium}
                  >
                    {String(value)}
                  </text>
                </g>
              ),
            }}
            enableArea
            areaOpacity={0.18}
            enableGridX={false}
            enableGridY={false}
            enablePoints={false}
            lineWidth={1}
            useMesh
            curve="linear"
            tooltip={({ point }) => (
              <ChartTooltip
                color={String(point.seriesColor)}
                label={String(point.data.x)}
                value={formatValue(Number(point.data.y))}
              />
            )}
          />
        ) : (
          <UsageEmptyState />
        )}
      </div>
    </Card>
  )
}

export function UsageEmptyState({
  message = 'No data available',
}: {
  message?: string
}) {
  const theme = useTheme()

  return (
    <div
      css={{
        ...theme.partials.text.caption,
        color: theme.colors['text-xlight'],
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        height: '100%',
        textAlign: 'center',
      }}
    >
      {message}
    </div>
  )
}
