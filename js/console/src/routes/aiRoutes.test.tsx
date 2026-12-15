import { render, screen } from '@testing-library/react'
import { cloneElement } from 'react'
import { MemoryRouter, Route, Routes, useLocation } from 'react-router-dom'
import { describe, expect, it } from 'vitest'
import { aiRoutes } from './aiRoutes'

function Landed() {
  return <div data-testid="landed">{useLocation().pathname}</div>
}

function landOn(path: string) {
  render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        {aiRoutes.map((route, i) => cloneElement(route, { key: i }))}
        <Route
          path="/cd/*"
          element={<Landed />}
        />
        <Route
          path="/workbenches"
          element={<Landed />}
        />
      </Routes>
    </MemoryRouter>
  )
  return screen.getByTestId('landed').textContent
}

describe('the retired plural ai pages', () => {
  it.each(['/ai', '/ai/agent-runs', '/ai/threads'])(
    'send %s to workbenches',
    (path) => {
      expect(landOn(path)).toBe('/workbenches')
    }
  )

  it.each([
    ['/ai/sentinels', '/cd/sentinels'],
    ['/ai/sentinels/s1', '/cd/sentinels/s1'],
    ['/ai/sentinels/s1/runs/r1', '/cd/sentinels/s1/runs/r1'],
    [
      '/ai/sentinels/s1/runs/r1/jobs/j1/output',
      '/cd/sentinels/s1/runs/r1/jobs/j1/output',
    ],
  ])('send old sentinel link %s to %s', (from, to) => {
    expect(landOn(from)).toBe(to)
  })
})
