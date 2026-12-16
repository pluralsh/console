import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it } from 'vitest'

import { styledThemeDark, styledThemeLight } from '../theme'
import DiffViewer from './DiffViewer'

// @ts-expect-error React's act() environment flag
globalThis.IS_REACT_ACT_ENVIRONMENT = true
globalThis.ResizeObserver = class {
  observe() {}
  unobserve() {}
  disconnect() {}
}

const diffStyles = () =>
  document.head.querySelectorAll('style[data-emotion^="react-diff"]').length

let roots: (() => void)[] = []
afterEach(() => {
  roots.forEach((unmount) => unmount())
  roots = []
})

// the viewer computes its diff asynchronously after mounting, so the mount
// waits for that to settle too
async function mount(count: number, theme = styledThemeDark) {
  const container = document.createElement('div')
  document.body.appendChild(container)
  const root = createRoot(container)
  await act(async () =>
    root.render(
      <ThemeProvider theme={theme}>
        {Array.from({ length: count }, (_, i) => (
          <DiffViewer
            key={i}
            asCard={false}
            oldValue={`a\nb${i}\n`}
            newValue={`a\nc${i}\n`}
            splitView={false}
          />
        ))}
      </ThemeProvider>
    )
  )
  roots.push(() => {
    act(() => root.unmount())
    container.remove()
  })
  return container
}

describe('DiffViewer', () => {
  // the library computes and injects a stylesheet per viewer: if an upgrade
  // stops it using the shared one, every viewer injects its own again
  it('shares one stylesheet between all viewers of a theme', async () => {
    await mount(1)
    const afterOne = diffStyles()
    expect(afterOne).toBeGreaterThan(0)

    const container = await mount(20)
    expect(diffStyles()).toBe(afterOne)

    const classes = [...container.querySelectorAll('table')].map(
      (t) => t.className
    )
    expect(new Set(classes).size).toBe(1)
  })

  it('styles another theme apart', async () => {
    await mount(1, styledThemeDark)
    const dark = diffStyles()
    await mount(1, styledThemeLight)
    expect(diffStyles()).toBeGreaterThan(dark)
  })
})
