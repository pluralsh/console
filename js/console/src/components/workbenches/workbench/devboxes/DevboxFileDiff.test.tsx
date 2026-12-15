import { styledThemeDark } from '@pluralsh/design-system'
import { act, render } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { DevboxFileDiff, estimatedBodyHeight } from './DevboxFileDiff'

// an IntersectionObserver whose targets intersect only when told to
const observers: ((entries: { isIntersecting: boolean }[]) => void)[] = []
class FakeIntersectionObserver {
  constructor(cb: (entries: { isIntersecting: boolean }[]) => void) {
    observers.push(cb)
  }
  observe() {}
  unobserve() {}
  disconnect() {}
}

afterEach(() => {
  observers.length = 0
  vi.unstubAllGlobals()
})

const diff = { path: 'lib/a.ex', oldText: 'a\nb\n', newText: 'a\nc\n' }

const renderDiff = () =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxFileDiff diff={diff} />
    </ThemeProvider>
  )

describe('DevboxFileDiff', () => {
  it('renders its diff only once it nears the viewport, holding its place until then', () => {
    vi.stubGlobal('IntersectionObserver', FakeIntersectionObserver)
    const { container } = renderDiff()
    const body = container.querySelector(
      '[data-content="diff"] > :last-child'
    ) as HTMLElement

    expect(container.textContent).toContain('lib/a.ex')
    expect(body.childElementCount).toBe(0)
    expect(body.style.height).toBe(`${estimatedBodyHeight(1, 1)}px`)

    act(() => observers.forEach((cb) => cb([{ isIntersecting: true }])))
    expect(body.childElementCount).toBeGreaterThan(0)
    expect(body.style.height).toBe('')
  })

  it('renders at once where nothing can tell it whether it is visible', () => {
    vi.stubGlobal('IntersectionObserver', undefined)
    const { container } = renderDiff()
    const body = container.querySelector(
      '[data-content="diff"] > :last-child'
    ) as HTMLElement
    expect(body.childElementCount).toBeGreaterThan(0)
  })

  it('estimates up to the body cap', () => {
    expect(estimatedBodyHeight(1, 1)).toBe(8 * 24)
    expect(estimatedBodyHeight(500, 0)).toBe(420)
  })
})
