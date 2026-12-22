import { act, renderHook } from '@testing-library/react'
import { ReactNode } from 'react'
import { MemoryRouter, useSearchParams } from 'react-router-dom'
import { describe, expect, it } from 'vitest'

import { useDevboxPanel } from './DevboxControlPanel'

function usePanel() {
  return { panel: useDevboxPanel(), params: useSearchParams()[0] }
}

const at = (path: string) =>
  function Wrapper({ children }: { children: ReactNode }) {
    return <MemoryRouter initialEntries={[path]}>{children}</MemoryRouter>
  }

describe('files linked from a thread', () => {
  it('open in the side panel, leaving the main view to the conversation', () => {
    const { result } = renderHook(usePanel, { wrapper: at('/?thread=t-1') })

    act(() => result.current.panel.peekFile('/home/dev/notes.md'))

    expect(result.current.panel.panelFile).toBe('/home/dev/notes.md')
    expect(result.current.panel.tab).toBe('files')
    expect(result.current.panel.viewedFile).toBeNull()
    expect(result.current.params.get('thread')).toBe('t-1')
  })

  it('can be moved to the main view', () => {
    const { result } = renderHook(usePanel, { wrapper: at('/') })

    act(() => result.current.panel.peekFile('/home/dev/notes.md'))
    act(() => result.current.panel.panelFileToMain('/home/dev/notes.md'))

    expect(result.current.panel.panelFile).toBeNull()
    expect(result.current.panel.viewedFile).toBe('/home/dev/notes.md')
  })

  it('a directory is only revealed in the tree', () => {
    const { result } = renderHook(usePanel, { wrapper: at('/') })

    act(() => result.current.panel.peekFile('/home/dev/src/'))

    expect(result.current.panel.panelFile).toBeNull()
    expect(result.current.panel.file).toBe('/home/dev/src/')
    expect(result.current.panel.viewedFile).toBeNull()
  })
})
