import { describe, expect, it } from 'vitest'
import { sidePanelBounds } from './TopLevelSidePanelState'

describe('sidePanelBounds', () => {
  it('leaves the panel alone when the page asks for no room', () => {
    expect(sidePanelBounds(500, undefined, 1000)).toEqual({ minWidth: 500 })
  })

  it('stops the panel short of the room the page asked for', () => {
    expect(sidePanelBounds(500, 800, 1500)).toEqual({
      minWidth: 500,
      maxWidthPx: 700,
    })
  })

  it("goes under the panel's usual minimum for the page's room", () => {
    expect(sidePanelBounds(500, 800, 1200)).toEqual({
      minWidth: 400,
      maxWidthPx: 400,
    })
  })

  it('keeps a usable panel on a window too narrow for both', () => {
    expect(sidePanelBounds(500, 800, 900)).toEqual({
      minWidth: 360,
      maxWidthPx: 360,
    })
  })
})
