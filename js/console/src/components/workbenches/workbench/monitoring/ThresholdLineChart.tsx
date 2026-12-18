import { useResizeObserver } from '@pluralsh/design-system'
import { Line } from '@nivo/line'
import { SliceTooltip } from 'components/utils/ChartTooltip'
import { dateFormat, useGraphTheme } from 'components/utils/Graph'
import { niceTimeTicks } from 'components/utils/timeTicks'
import { isEmpty } from 'lodash'
import { useCallback, useRef, useState } from 'react'
import styled, { useTheme } from 'styled-components'
import { COLORS } from 'utils/color'
import { thresholdYScale } from './thresholdScale'

export const CHART_HEIGHT_PX = 280
const THRESHOLD_CHART_MARGIN = { top: 20, right: 20, bottom: 32, left: 48 }

export type ThresholdChartPoint = { x: Date; y: number }

// Metric results (unix seconds, string values over the wire) as chart points,
// dropping any that don't parse.
export function metricsToThresholdPoints(
  metrics: Nullable<
    Nullable<{ timestamp?: Nullable<unknown>; value?: Nullable<string> }>[]
  >
): ThresholdChartPoint[] {
  return (metrics ?? []).flatMap((m) => {
    // :long arrives as a string over the wire
    const ts = m?.timestamp != null ? Number(m.timestamp) : NaN
    const value = m?.value != null ? parseFloat(m.value) : NaN
    if (Number.isNaN(ts) || Number.isNaN(value)) return []
    return [{ x: new Date(ts * 1000), y: value }]
  })
}

// A single series plotted against a dashed threshold line, sized to its
// container. Used by monitor previews and alert timeseries.
export function ThresholdLineChart({
  id,
  points,
  threshold,
  yMin,
}: {
  id: string
  points: ThresholdChartPoint[]
  threshold: number
  // lowest value the y axis may start at, e.g. 0 for counts
  yMin?: number
}) {
  const graphTheme = useGraphTheme()
  const { colors } = useTheme()
  const thresholdLayer = useThresholdLayer(threshold)

  const chartRef = useRef<HTMLDivElement>(null)
  const [size, setSize] = useState({ width: 0, height: 0 })
  useResizeObserver(chartRef, (rect) => {
    const width = Math.floor(rect.width)
    const height = Math.floor(rect.height)
    setSize((prev) =>
      prev.width === width && prev.height === height ? prev : { width, height }
    )
  })

  return (
    <GraphWrapperSC ref={chartRef}>
      {size.width > 0 && size.height > 0 && (
        <Line
          width={size.width}
          height={size.height}
          theme={graphTheme}
          data={[{ id, data: points }]}
          tooltip={SliceTooltip}
          colors={COLORS}
          layers={[
            'grid',
            'axes',
            'areas',
            'crosshair',
            'lines',
            'markers',
            thresholdLayer,
            'points',
            'slices',
            'mesh',
          ]}
          margin={THRESHOLD_CHART_MARGIN}
          xScale={{ type: 'time', format: 'native' }}
          yScale={thresholdYScale(
            points.map((point) => point.y),
            threshold,
            yMin
          )}
          xFormat={dateFormat}
          lineWidth={1}
          enablePoints={false}
          useMesh
          {...thresholdTimeAxis(points, size.width)}
          markers={[
            {
              axis: 'y',
              value: threshold,
              lineStyle: {
                stroke: colors['border-danger'],
                strokeDasharray: '6 4',
              },
            },
          ]}
        />
      )}
    </GraphWrapperSC>
  )
}

function thresholdTimeAxis(points: { x: Date }[], width: number) {
  if (isEmpty(points)) return { axisBottom: { tickRotation: 0 } }
  const { ticks, format } = niceTimeTicks(
    points[0].x,
    points[points.length - 1].x,
    width - THRESHOLD_CHART_MARGIN.left - THRESHOLD_CHART_MARGIN.right,
    {
      overhangPx: {
        left: THRESHOLD_CHART_MARGIN.left,
        right: THRESHOLD_CHART_MARGIN.right,
      },
    }
  )
  return {
    gridXValues: ticks,
    axisBottom: { format, tickValues: ticks, tickRotation: 0, tickPadding: 8 },
  }
}

function useThresholdLayer(value: number) {
  const { colors } = useTheme()
  return useCallback(
    ({
      yScale,
      innerWidth,
    }: {
      yScale: (v: number) => number
      innerWidth: number
    }) => (
      <text
        x={innerWidth}
        y={yScale(value)}
        dy="-0.5em"
        textAnchor="end"
        css={{ fill: colors['border-danger'], fontSize: '0.75rem' }}
      >
        Threshold {value}
      </text>
    ),
    [colors, value]
  )
}

const GraphWrapperSC = styled.div({
  height: '100%',
  width: '100%',
})
