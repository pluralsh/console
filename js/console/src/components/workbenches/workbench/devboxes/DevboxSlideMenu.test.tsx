import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'

import { DevboxSlideMenu, MenuAction } from './DevboxSlideMenu'

const ITEM_HEIGHT = 30

const action = (key: string): MenuAction => ({ key, label: key })
const MAIN = [action('more'), action('snapshot'), action('stop')]
const SUB = [
  ...['1h', '2h', '4h', '8h', 'custom', 'sleep'].map(action),
  action('back'),
]

// jsdom has no layout: a menu panel is as tall as its items
const offsetHeight = Object.getOwnPropertyDescriptor(
  HTMLElement.prototype,
  'offsetHeight'
)
beforeAll(() => {
  Object.defineProperty(HTMLElement.prototype, 'offsetHeight', {
    configurable: true,
    get(this: HTMLElement) {
      return this.getAttribute('role') === 'menu'
        ? this.querySelectorAll('[role="menuitem"]').length * ITEM_HEIGHT
        : 0
    },
  })
  vi.stubGlobal(
    'ResizeObserver',
    class {
      observe() {}
      disconnect() {}
    }
  )
})
afterAll(() => {
  if (offsetHeight)
    Object.defineProperty(HTMLElement.prototype, 'offsetHeight', offsetHeight)
  vi.unstubAllGlobals()
})

function renderMenu(onSelect = vi.fn()) {
  render(
    <ThemeProvider theme={styledThemeDark}>
      <DevboxSlideMenu
        main={MAIN}
        sub={SUB}
        submenuKey="more"
        backKey="back"
        onSelect={onSelect}
      />
    </ThemeProvider>
  )
  fireEvent.click(screen.getByRole('button'))
  return onSelect
}

// the card holding both panels' sliding track
const card = () =>
  screen.getAllByRole('menu', { hidden: true })[0].parentElement!.parentElement!

describe('DevboxSlideMenu', () => {
  it('is as tall as the showing panel, not the taller one', async () => {
    renderMenu()
    await waitFor(() =>
      expect(card().style.height).toBe(`${MAIN.length * ITEM_HEIGHT}px`)
    )

    fireEvent.click(screen.getByText('more'))
    await waitFor(() =>
      expect(card().style.height).toBe(`${SUB.length * ITEM_HEIGHT}px`)
    )

    fireEvent.click(screen.getByText('back'))
    await waitFor(() =>
      expect(card().style.height).toBe(`${MAIN.length * ITEM_HEIGHT}px`)
    )
  })

  it('focuses the panel rather than an item when opened', async () => {
    renderMenu()
    await waitFor(() =>
      expect(document.activeElement?.getAttribute('role')).toBe('menu')
    )
  })

  it('selects an item and leaves the submenu keys to itself', async () => {
    const onSelect = renderMenu()
    fireEvent.click(await screen.findByText('more'))
    expect(onSelect).not.toHaveBeenCalled()
    fireEvent.click(screen.getByText('back'))
    fireEvent.click(screen.getByText('snapshot'))
    expect(onSelect).toHaveBeenCalledWith('snapshot')
  })
})
