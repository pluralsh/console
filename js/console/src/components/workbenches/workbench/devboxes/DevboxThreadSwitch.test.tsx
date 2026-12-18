import { styledThemeDark } from '@pluralsh/design-system'
import { act, fireEvent, render, screen } from '@testing-library/react'
import {
  createMemoryRouter,
  RouterProvider,
  useSearchParams,
} from 'react-router-dom'
import { WORKBENCH_DEVBOX_THREAD_QUERY_PARAM } from 'routes/workbenchesRoutesConsts'
import { ThemeProvider } from 'styled-components'
import { useLayoutEffect } from 'react'
import { describe, expect, it } from 'vitest'
import {
  DevboxThreadSwitchIndicator,
  DevboxThreadSwitchProvider,
  useBeginDevboxThreadSwitch,
  useDevboxThreadSwitching,
} from './DevboxThreadSwitch'

// what each committed render showed, as [thread in the URL, thread switching to]
let commits: [Nullable<string>, Nullable<string>][] = []

function Page() {
  const [params, setParams] = useSearchParams()
  const begin = useBeginDevboxThreadSwitch()
  const switching = useDevboxThreadSwitching()
  const shown = params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
  useLayoutEffect(() => {
    commits.push([shown, switching])
  })
  const open = (id: string) => {
    begin(id)
    setParams({ [WORKBENCH_DEVBOX_THREAD_QUERY_PARAM]: id })
  }
  return (
    <>
      <span data-testid="shown">
        {params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)}
      </span>
      <span data-testid="switching">{switching ?? ''}</span>
      <button onClick={() => open('t2')}>open t2</button>
      <button onClick={() => open('t1')}>open t1</button>
      <button
        onClick={() => {
          begin('t3')
          setParams({ [WORKBENCH_DEVBOX_THREAD_QUERY_PARAM]: 't4' })
        }}
      >
        redirected
      </button>
      <DevboxThreadSwitchIndicator />
    </>
  )
}

const renderPage = () =>
  render(
    <ThemeProvider theme={styledThemeDark}>
      <RouterProvider
        router={createMemoryRouter(
          [
            {
              path: '/',
              element: (
                <DevboxThreadSwitchProvider>
                  <Page />
                </DevboxThreadSwitchProvider>
              ),
            },
          ],
          { initialEntries: [`/?${WORKBENCH_DEVBOX_THREAD_QUERY_PARAM}=t1`] }
        )}
      />
    </ThemeProvider>
  )

describe('DevboxThreadSwitch', () => {
  it('shows the switch until the thread opened is on screen', async () => {
    renderPage()
    expect(
      screen.queryByRole('progressbar', { name: 'Opening session' })
    ).toBeNull()
    commits = []

    act(() => fireEvent.click(screen.getByText('open t2')))
    expect(
      await screen.findByText('t2', { selector: '[data-testid="shown"]' })
    ).toBeTruthy()

    // the click committed on its own, with the old thread still in the URL,
    // before the router's transition brought in the new one
    expect(commits[0]).toEqual(['t1', 't2'])
    expect(commits.at(-1)).toEqual(['t2', null])
    expect(screen.getByTestId('switching').textContent).toBe('')
    expect(
      screen.queryByRole('progressbar', { name: 'Opening session' })
    ).toBeNull()
  })

  it('opening the thread already open shows no switch', () => {
    renderPage()
    act(() => fireEvent.click(screen.getByText('open t1')))
    expect(screen.getByTestId('switching').textContent).toBe('')
  })

  it("ends once the URL moves, even somewhere it didn't ask for", async () => {
    renderPage()
    act(() => fireEvent.click(screen.getByText('redirected')))
    expect(
      await screen.findByText('t4', { selector: '[data-testid="shown"]' })
    ).toBeTruthy()
    expect(screen.getByTestId('switching').textContent).toBe('')
  })
})
