import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { StrictMode } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { AttachmentShelf, pendingAttachmentItems } from './ChatAttachments'

describe('AttachmentShelf', () => {
  it('keeps the active preview URL alive across rerenders and releases it on unmount', () => {
    const active = new Set<string>()
    let nextId = 0
    class TestURL extends URL {
      static createObjectURL() {
        const url = `blob:preview-${++nextId}`
        active.add(url)
        return url
      }

      static revokeObjectURL(url: string) {
        active.delete(url)
      }
    }
    vi.stubGlobal('URL', TestURL)
    try {
      const file = new File(['image'], 'pending.png', { type: 'image/png' })
      const shelf = () => (
        <StrictMode>
          <ThemeProvider theme={styledThemeDark}>
            <AttachmentShelf items={pendingAttachmentItems([file], vi.fn())} />
          </ThemeProvider>
        </StrictMode>
      )
      const { rerender, unmount } = render(shelf())
      const src = () => screen.getByAltText('pending.png').getAttribute('src')
      const url = src()
      expect(active).toEqual(new Set([url]))
      rerender(shelf())
      expect(src()).toBe(url)
      expect(active).toEqual(new Set([url]))
      unmount()
      expect(active.size).toBe(0)
    } finally {
      vi.unstubAllGlobals()
    }
  })

  it('expands an image attachment, linking the file from the lightbox', async () => {
    render(
      <ThemeProvider theme={styledThemeDark}>
        <MemoryRouter>
          <div id={styledThemeDark.portals.default.id} />
          <AttachmentShelf
            items={[
              {
                key: 'a',
                name: 'screenshot.png',
                imageUrl: 'https://example.com/screenshot.png',
                to: '/workbenches/w/files/screenshot.png',
              },
            ]}
          />
        </MemoryRouter>
      </ThemeProvider>
    )

    // the thumbnail no longer navigates away: it opens the image
    expect(screen.queryByRole('link')).toBeNull()
    fireEvent.click(
      screen.getByRole('button', { name: 'Expand screenshot.png' })
    )

    const dialog = await screen.findByRole('dialog')
    expect(dialog.querySelector('img')?.getAttribute('src')).toBe(
      'https://example.com/screenshot.png'
    )
    expect(
      screen.getByRole('link', { name: /Open file/ }).getAttribute('href')
    ).toBe('/workbenches/w/files/screenshot.png')
  })
})
