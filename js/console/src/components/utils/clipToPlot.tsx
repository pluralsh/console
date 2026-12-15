import type { LineCustomSvgLayerProps, LineSeries } from '@nivo/line'
import { useId } from 'react'

// Stroke overhang kept at the plot's top and bottom so a line sitting on the
// min or max isn't shaved in half. The sides stay exact: that's the point.
const CLIP_PAD_Y = 2

type ClippableSeries = LineSeries & { dashed?: boolean }

/**
 * Nivo draws a series wherever its points land, so a pinned time window (or a
 * y scale tighter than the data) lets lines spill out over the axes and
 * margins. Everything that draws series wraps itself in this clip.
 */
export function PlotClip({
  innerWidth,
  innerHeight,
  children,
}: {
  innerWidth: number
  innerHeight: number
  children: React.ReactNode
}) {
  const id = useId()
  return (
    <g>
      <defs>
        <clipPath id={id}>
          <rect
            x={0}
            y={-CLIP_PAD_Y}
            width={Math.max(innerWidth, 0)}
            height={Math.max(innerHeight + 2 * CLIP_PAD_Y, 0)}
          />
        </clipPath>
      </defs>
      <g clipPath={`url(#${id})`}>{children}</g>
    </g>
  )
}

/**
 * Area layer that stays inside the plot; dashed (reference) series get none.
 * Like nivo's own `areas` layer, it draws nothing unless `enableArea` is set.
 */
export function ClippedAreas<S extends ClippableSeries>({
  areaBlendMode,
  areaGenerator,
  areaOpacity,
  enableArea,
  innerHeight,
  innerWidth,
  series,
}: LineCustomSvgLayerProps<S>) {
  if (!enableArea) return null
  return (
    <PlotClip
      innerWidth={innerWidth}
      innerHeight={innerHeight}
    >
      {series
        .filter(({ dashed }) => !dashed)
        .map(({ color, data, id }) => (
          <path
            key={id}
            d={areaGenerator(data.map(({ position }) => position)) ?? undefined}
            fill={color}
            fillOpacity={areaOpacity}
            style={{ mixBlendMode: areaBlendMode }}
          />
        ))}
    </PlotClip>
  )
}

/** Line layer that stays inside the plot, with dashed series support. */
export function ClippedLines<S extends ClippableSeries>({
  innerHeight,
  innerWidth,
  lineGenerator,
  lineWidth,
  series,
}: LineCustomSvgLayerProps<S>) {
  return (
    <PlotClip
      innerWidth={innerWidth}
      innerHeight={innerHeight}
    >
      {series.map(({ color, dashed, data, id }) => (
        <path
          key={id}
          d={lineGenerator(data.map(({ position }) => position)) ?? undefined}
          fill="none"
          stroke={color}
          strokeDasharray={dashed ? '6 4' : undefined}
          strokeWidth={lineWidth}
        />
      ))}
    </PlotClip>
  )
}

/** Canvas counterpart: layers between `startCanvasClip` and `endCanvasClip` stay inside the plot. */
export function startCanvasClip(
  ctx: CanvasRenderingContext2D,
  { innerWidth, innerHeight }: { innerWidth: number; innerHeight: number }
) {
  ctx.save()
  ctx.beginPath()
  ctx.rect(0, -CLIP_PAD_Y, innerWidth, innerHeight + 2 * CLIP_PAD_Y)
  ctx.clip()
}

export function endCanvasClip(ctx: CanvasRenderingContext2D) {
  ctx.restore()
}
