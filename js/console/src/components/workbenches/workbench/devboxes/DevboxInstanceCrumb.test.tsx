import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import {
  DevboxInstanceStatus,
  DevboxInstanceTinyFragment,
} from 'generated/graphql'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { SwitcherRow } from './DevboxInstanceCrumb'

const instance = {
  id: 'inst-1',
  name: 'deep-island',
  status: DevboxInstanceStatus.Failed,
  statusReason: null,
  foregroundState: null,
} as DevboxInstanceTinyFragment

function renderRow(showStatus: boolean, onOpen = vi.fn()) {
  render(
    <ThemeProvider theme={styledThemeDark}>
      <MemoryRouter initialEntries={['/switcher']}>
        <Routes>
          <Route
            path="/switcher"
            element={
              <SwitcherRow
                instance={instance}
                to="/instances/inst-1"
                current={false}
                showStatus={showStatus}
                showUser={false}
                favorited={false}
                onToggleFavorite={vi.fn()}
                onOpen={onOpen}
              />
            }
          />
          <Route
            path="/instances/inst-1"
            element={<div>instance page</div>}
          />
        </Routes>
      </MemoryRouter>
    </ThemeProvider>
  )
  return onOpen
}

describe('SwitcherRow', () => {
  it('opens the instance from its status icon too', () => {
    const onOpen = renderRow(true)
    // the icon sits above the row's link for its tooltip, so it links itself
    const icon = screen.getByRole('img', { name: 'Failed', hidden: true })
    // the row's own link is the one keyboard users reach
    expect(icon.closest('a')?.getAttribute('tabindex')).toBe('-1')
    fireEvent.click(icon)
    expect(onOpen).toHaveBeenCalled()
    expect(screen.getByText('instance page')).toBeTruthy()
  })

  it('leaves the status icon out when the group header says it', () => {
    renderRow(false)
    expect(
      screen.queryByRole('img', { name: 'Failed', hidden: true })
    ).toBeNull()
    expect(screen.getAllByRole('link')).toHaveLength(1)
  })
})
