import { render, screen, waitFor } from '@testing-library/react'
import { describe, expect, it } from 'vitest'

import { Collapse } from './Collapse'

describe('Collapse', () => {
  it('keeps closing content until its slide is done, unable to take focus', async () => {
    const { rerender } = render(
      <Collapse open>
        <button type="button">inside</button>
      </Collapse>
    )
    expect(screen.getByText('inside')).toBeTruthy()

    rerender(
      <Collapse open={false}>
        <button type="button">inside</button>
      </Collapse>
    )
    // still there, sliding shut, but inert
    expect(screen.getByText('inside').closest('[inert]')).toBeTruthy()
    await waitFor(() => expect(screen.queryByText('inside')).toBeNull())

    rerender(
      <Collapse open>
        <button type="button">inside</button>
      </Collapse>
    )
    expect(screen.getByText('inside')).toBeTruthy()
  })
})
