import { act } from 'react'
import { createRoot } from 'react-dom/client'
import { expect, it, vi } from 'vitest'

import {
  BreadcrumbsProvider,
  useBreadcrumbs,
  useSetBreadcrumbs,
} from './BreadcrumbsContext'

it('updates inline breadcrumbs without a feedback loop', async () => {
  const renders = vi.fn()
  function Page({ label }: { label: string }) {
    // Exercise callers that allocate a fresh trail on every render.
    'use no memo'

    renders()
    if (renders.mock.calls.length > 8) throw Error('Breadcrumb update loop')
    const { breadcrumbs } = useSetBreadcrumbs([
      { label: <span>{label}</span>, textValue: label },
    ])

    return <span>{breadcrumbs[0]?.textValue}</span>
  }

  function Trail() {
    const { breadcrumbs } = useBreadcrumbs()

    return <nav>{breadcrumbs[0]?.label}</nav>
  }

  const container = document.createElement('div')
  const root = createRoot(container)
  const show = (label: string) =>
    act(async () => {
      root.render(
        <BreadcrumbsProvider>
          <Page label={label} />
          <Trail />
        </BreadcrumbsProvider>
      )
    })

  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true)
  try {
    await show('Cluster')
    expect(container.querySelector('nav')?.textContent).toBe('Cluster')
    await show('Workbench')
    expect(container.querySelector('nav')?.textContent).toBe('Workbench')
    expect(container.firstElementChild?.textContent).toBe('Workbench')
  } finally {
    await act(async () => root.unmount())
    vi.unstubAllGlobals()
  }
})
