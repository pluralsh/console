import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { WorkbenchToolType, WorkbenchTinyFragment } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { workbenchOptionItem } from './WorkbenchOptionItem'

describe('workbenchOptionItem', () => {
  it('shows the name over the description and the tools', () => {
    render(
      <ThemeProvider theme={styledThemeDark}>
        {workbenchOptionItem({
          id: 'wb-1',
          name: 'development',
          description: 'Where the console gets built',
          tools: [
            { id: 't-1', name: 'prom', tool: WorkbenchToolType.Prometheus },
          ] as WorkbenchTinyFragment['tools'],
        })}
      </ThemeProvider>
    )

    expect(screen.getByText('development')).toBeTruthy()
    expect(screen.getByText('Where the console gets built')).toBeTruthy()
  })
})
