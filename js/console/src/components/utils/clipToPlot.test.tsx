import { render } from '@testing-library/react'
import { describe, expect, it, vi } from 'vitest'
import { endCanvasClip, PlotClip, startCanvasClip } from './clipToPlot'

describe('PlotClip', () => {
  it('clips its children to the plot area', () => {
    const { container } = render(
      <svg>
        <PlotClip
          innerWidth={400}
          innerHeight={100}
        >
          <path d="M-50 0L500 0" />
        </PlotClip>
      </svg>
    )
    const rect = container.querySelector('clipPath rect')
    expect(rect?.getAttribute('x')).toBe('0')
    expect(rect?.getAttribute('width')).toBe('400')
    const id = container.querySelector('clipPath')?.id
    expect(id).toBeTruthy()
    const group = container.querySelector('g[clip-path]')
    expect(group?.getAttribute('clip-path')).toBe(`url(#${id})`)
    expect(group?.querySelector('path')).toBeTruthy()
  })
})

describe('canvas clip', () => {
  it('clips between save and restore', () => {
    const ctx = {
      save: vi.fn(),
      beginPath: vi.fn(),
      rect: vi.fn(),
      clip: vi.fn(),
      restore: vi.fn(),
    } as unknown as CanvasRenderingContext2D
    startCanvasClip(ctx, { innerWidth: 400, innerHeight: 100 })
    expect(ctx.rect).toHaveBeenCalledWith(0, -2, 400, 104)
    expect(ctx.clip).toHaveBeenCalled()
    endCanvasClip(ctx)
    expect(ctx.restore).toHaveBeenCalled()
  })
})
