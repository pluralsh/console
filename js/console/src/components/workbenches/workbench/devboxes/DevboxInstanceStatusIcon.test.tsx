import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import { DevboxForegroundState, DevboxInstanceStatus } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import {
  DevboxInstanceStatusIcon,
  instanceCondition,
} from './DevboxInstanceStatusIcon'

const instance = (
  status: DevboxInstanceStatus,
  statusReason: Nullable<string> = null,
  foregroundState: Nullable<DevboxForegroundState> = null
) => ({ status, statusReason, foregroundState })

describe('instanceCondition', () => {
  it('tells a box being woken from one starting for the first time', () => {
    expect(
      instanceCondition(instance(DevboxInstanceStatus.Provisioning, 'resuming'))
    ).toBe('resuming')
    expect(instanceCondition(instance(DevboxInstanceStatus.Provisioning))).toBe(
      'starting'
    )
    expect(instanceCondition(instance(DevboxInstanceStatus.Pending))).toBe(
      'starting'
    )
  })

  it('flags a live box with a thread waiting on someone', () => {
    expect(
      instanceCondition(
        instance(
          DevboxInstanceStatus.Running,
          null,
          DevboxForegroundState.RequiresAction
        )
      )
    ).toBe('needsYou')
    expect(instanceCondition(instance(DevboxInstanceStatus.Running))).toBe(
      'running'
    )
    expect(instanceCondition(instance(DevboxInstanceStatus.Cancelled))).toBe(
      'stopped'
    )
  })
})

describe('DevboxInstanceStatusIcon', () => {
  it('spins while resuming and shows an icon once settled', () => {
    const { container, rerender } = render(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxInstanceStatusIcon
          instance={instance(DevboxInstanceStatus.Provisioning, 'resuming')}
        />
      </ThemeProvider>
    )
    expect(screen.getByLabelText('resuming')).toBeTruthy()
    expect(container.querySelector('svg')).toBeNull()

    rerender(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxInstanceStatusIcon
          instance={instance(DevboxInstanceStatus.Suspended)}
        />
      </ThemeProvider>
    )
    expect(screen.getByLabelText('suspended')).toBeTruthy()
    expect(container.querySelector('svg')).toBeTruthy()
  })
})
