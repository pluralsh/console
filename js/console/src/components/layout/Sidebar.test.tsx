import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { use } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { afterEach, describe, expect, it, vi } from 'vitest'

import {
  SIDEBAR_COLLAPSED_WIDTH_PX,
  SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX,
  SIDEBAR_MAX_EXPANDED_WIDTH_PX,
  SIDEBAR_MIN_EXPANDED_WIDTH_PX,
  SidebarContext,
  SidebarProvider,
  SidebarResizeHandle,
} from './Sidebar'

function ExpandedProbe() {
  const { isExpanded } = use(SidebarContext)
  return <span>{isExpanded ? 'expanded' : 'collapsed'}</span>
}

function renderHandle() {
  const onResizingChange = vi.fn()
  render(
    <MemoryRouter>
      <ThemeProvider theme={styledThemeDark}>
        <SidebarProvider>
          <ExpandedProbe />
          <SidebarResizeHandle onResizingChange={onResizingChange} />
        </SidebarProvider>
      </ThemeProvider>
    </MemoryRouter>
  )
  const handle = screen.getByRole('separator', { name: 'Resize sidebar' })
  const width = () => Number(handle.getAttribute('aria-valuenow'))
  const isExpanded = () => !!screen.queryByText('expanded')

  // the handle's x on screen is its sidebar's width, so drags start from there
  const down = (clientX = width(), button = 0) =>
    fireEvent.pointerDown(handle, { clientX, button, pointerId: 1 })
  const move = (clientX: number) =>
    fireEvent.pointerMove(handle, { clientX, pointerId: 1 })
  const up = (clientX: number) =>
    fireEvent.pointerUp(handle, { clientX, pointerId: 1 })
  const drag = (to: number) => {
    down()
    move(to)
    up(to)
  }
  const key = (key: string) => fireEvent.keyDown(handle, { key })

  return {
    handle,
    width,
    isExpanded,
    down,
    move,
    up,
    drag,
    key,
    onResizingChange,
  }
}

describe('SidebarResizeHandle', () => {
  afterEach(() => {
    localStorage.clear()
    sessionStorage.clear()
  })

  it('starts collapsed at the collapsed width', () => {
    const { width, isExpanded } = renderHandle()

    expect(width()).toBe(SIDEBAR_COLLAPSED_WIDTH_PX)
    expect(isExpanded()).toBe(false)
  })

  it('drags wider and narrower within the expanded range', () => {
    const { width, isExpanded, down, move, up } = renderHandle()

    down()
    move(300)
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(300)

    move(250)
    expect(width()).toBe(250)
    up(250)
    expect(width()).toBe(250)
  })

  it('resizes by how far it moves, wherever on the handle it was grabbed', () => {
    const { width, drag, down, move, up } = renderHandle()
    drag(300)

    // the handle straddles the edge, so it can be grabbed a few pixels off it
    down(297)
    move(347)
    expect(width()).toBe(350)
    up(347)
  })

  it('stops at the widest and narrowest expanded widths', () => {
    const { width, isExpanded, down, move, up } = renderHandle()

    down()
    move(SIDEBAR_MAX_EXPANDED_WIDTH_PX + 200)
    expect(width()).toBe(SIDEBAR_MAX_EXPANDED_WIDTH_PX)

    // narrower than the narrowest, but not yet past the collapse point
    move(SIDEBAR_MIN_EXPANDED_WIDTH_PX - 20)
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(SIDEBAR_MIN_EXPANDED_WIDTH_PX)
    up(SIDEBAR_MIN_EXPANDED_WIDTH_PX - 20)
  })

  it('collapses dragged past the collapse point, and expands dragged back out', () => {
    const { width, isExpanded, drag, down, move, up } = renderHandle()
    drag(300)

    down()
    move(80)
    expect(isExpanded()).toBe(false)
    expect(width()).toBe(SIDEBAR_COLLAPSED_WIDTH_PX)

    // in the same drag
    move(260)
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(260)
    up(260)
  })

  it('expands a collapsed sidebar dragged out, from its collapsed width', () => {
    const { width, isExpanded, drag } = renderHandle()

    // not far enough to reach the collapse point
    drag(SIDEBAR_COLLAPSED_WIDTH_PX + 20)
    expect(isExpanded()).toBe(false)

    drag(240)
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(240)
  })

  it('keeps an expanded width it was collapsed from, for the next expand', () => {
    const { width, isExpanded, drag, key } = renderHandle()
    drag(320)
    drag(40)
    expect(isExpanded()).toBe(false)

    key('ArrowRight')
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(320)
  })

  it('stops resizing when the drag ends, is cancelled or loses capture', () => {
    const { handle, width, down, move, up } = renderHandle()

    down()
    move(300)
    up(300)
    move(350)
    expect(width()).toBe(300)

    down()
    move(320)
    fireEvent.pointerCancel(handle, { pointerId: 1 })
    move(380)
    // left where it was when cancelled
    expect(width()).toBe(320)

    down()
    move(340)
    fireEvent.lostPointerCapture(handle, { pointerId: 1 })
    move(200)
    expect(width()).toBe(340)
  })

  it('reports when a drag starts and ends, once each', () => {
    const { handle, down, move, up, onResizingChange } = renderHandle()

    down()
    expect(onResizingChange).toHaveBeenLastCalledWith(true)
    move(300)
    up(300)
    expect(onResizingChange).toHaveBeenLastCalledWith(false)
    // the capture lost on release doesn't end it again
    fireEvent.lostPointerCapture(handle, { pointerId: 1 })
    expect(onResizingChange.mock.calls).toEqual([[true], [false]])
  })

  it("doesn't drag with other mouse buttons", () => {
    const { width, isExpanded, down, move, onResizingChange } = renderHandle()

    down(SIDEBAR_COLLAPSED_WIDTH_PX, 2)
    move(300)
    expect(isExpanded()).toBe(false)
    expect(width()).toBe(SIDEBAR_COLLAPSED_WIDTH_PX)
    expect(onResizingChange).not.toHaveBeenCalled()
  })

  it('steps with the arrow keys, collapsing and expanding past the ends', () => {
    const { width, isExpanded, drag, key } = renderHandle()

    // collapsed, left does nothing and right expands
    key('ArrowLeft')
    expect(isExpanded()).toBe(false)
    key('ArrowRight')
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX)

    key('ArrowRight')
    expect(width()).toBe(SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX + 16)
    key('ArrowLeft')
    key('ArrowLeft')
    expect(width()).toBe(SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX - 16)

    // at the narrowest, a step narrower collapses it
    drag(SIDEBAR_MIN_EXPANDED_WIDTH_PX)
    expect(width()).toBe(SIDEBAR_MIN_EXPANDED_WIDTH_PX)
    key('ArrowLeft')
    expect(isExpanded()).toBe(false)
    expect(width()).toBe(SIDEBAR_COLLAPSED_WIDTH_PX)

    // and at the widest, a step wider stays there
    key('ArrowRight')
    drag(SIDEBAR_MAX_EXPANDED_WIDTH_PX)
    key('ArrowRight')
    expect(width()).toBe(SIDEBAR_MAX_EXPANDED_WIDTH_PX)
  })

  it('ignores other keys', () => {
    const { width, key } = renderHandle()

    key('ArrowUp')
    key('Enter')
    expect(width()).toBe(SIDEBAR_COLLAPSED_WIDTH_PX)
  })

  it('resets to the default width on double-click, expanding it', () => {
    const { handle, width, isExpanded, drag } = renderHandle()

    drag(350)
    fireEvent.doubleClick(handle)
    expect(width()).toBe(SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX)

    drag(40)
    expect(isExpanded()).toBe(false)
    fireEvent.doubleClick(handle)
    expect(isExpanded()).toBe(true)
    expect(width()).toBe(SIDEBAR_DEFAULT_EXPANDED_WIDTH_PX)
  })
})
