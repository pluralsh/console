import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { AttachmentShelf } from './ChatAttachments'

describe('AttachmentShelf', () => {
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
