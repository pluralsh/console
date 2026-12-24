import { useTheme } from 'styled-components'

export const useChartTheme = () => {
  const theme = useTheme()

  return {
    tooltip: { container: { background: '#2A2E37', color: '#FFFFFF' } },
    background: 'transparent',
    axis: {
      ticks: {
        text: {
          fill: theme.colors['text-light'],
          ...theme.partials.text.body2,
          fontSize: '0.625rem',
        },
      },
    },
    grid: {
      line: {
        strokeWidth: 0.75,
        stroke: theme.colors['border-fill-three'],
      },
    },
    crosshair: { line: { stroke: theme.colors['icon-light'] } },
  }
}

// Shared look for the area under line charts (Figma usage charts): the series
// colour fading from 30% opacity at the line down to transparent at the
// baseline, under a 1.5px line. Spread `lineChartAreaProps` into a nivo
// <ResponsiveLine>; nivo derives one gradient per series colour from the
// `inherit` stops. Custom layers that draw their own area can reuse
// CHART_AREA_GRADIENT_STOPS via <ChartAreaGradient>.
export const CHART_LINE_WIDTH = 1.5
export const CHART_AREA_GRADIENT_STOPS = [
  { offset: 0, opacity: 0.3 },
  { offset: 100, opacity: 0 },
]
const CHART_AREA_GRADIENT_ID = 'chart-area-gradient'

export const lineChartAreaProps = {
  enableArea: true,
  areaOpacity: 1,
  lineWidth: CHART_LINE_WIDTH,
  defs: [
    {
      id: CHART_AREA_GRADIENT_ID,
      type: 'linearGradient',
      colors: CHART_AREA_GRADIENT_STOPS.map((stop) => ({
        ...stop,
        color: 'inherit',
      })),
    },
  ],
  fill: [{ match: '*' as const, id: CHART_AREA_GRADIENT_ID }],
}

export function ChartAreaGradient({
  id,
  color,
}: {
  id: string
  color: string
}) {
  return (
    <defs>
      <linearGradient
        id={id}
        x1={0}
        x2={0}
        y1={0}
        y2={1}
      >
        {CHART_AREA_GRADIENT_STOPS.map(({ offset, opacity }) => (
          <stop
            key={offset}
            offset={`${offset}%`}
            stopColor={color}
            stopOpacity={opacity}
          />
        ))}
      </linearGradient>
    </defs>
  )
}
