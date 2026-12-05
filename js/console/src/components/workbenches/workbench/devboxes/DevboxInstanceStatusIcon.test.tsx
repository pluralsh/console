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
  const renderIcon = (i: ReturnType<typeof instance>, resuming = false) =>
    render(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxInstanceStatusIcon
          instance={i}
          resuming={resuming}
        />
      </ThemeProvider>
    )

  it('fills the ring further the closer the box is to running', () => {
    const { container: suspended } = renderIcon(
      instance(DevboxInstanceStatus.Suspended)
    )
    // asleep: a dashed ring alone
    expect(suspended.querySelectorAll('svg > rect, path')).toHaveLength(1)
    expect(
      suspended.querySelector('svg > rect')?.getAttribute('stroke-dasharray')
    ).toBeTruthy()

    // ended, stopped or completed: filled
    for (const status of [
      DevboxInstanceStatus.Cancelled,
      DevboxInstanceStatus.Completed,
    ]) {
      const { container } = renderIcon(instance(status))
      expect(container.querySelectorAll('svg > rect')).toHaveLength(2)
    }

    const { container: running } = renderIcon(
      instance(DevboxInstanceStatus.Running)
    )
    expect(running.querySelectorAll('svg > rect')).toHaveLength(2)
    expect(running.querySelector('[data-chase]')).toBeNull()
    // the fill's softened, the outline isn't
    const [outline, inner] = running.querySelectorAll('svg > rect')
    expect(outline.getAttribute('fill-opacity')).toBeNull()
    expect(inner.getAttribute('fill-opacity')).toBe('0.6')
    // squared like the workbench's buttons
    expect(running.querySelector('svg > rect')?.getAttribute('rx')).toBe('3')

    const { container: needsYou } = renderIcon(
      instance(
        DevboxInstanceStatus.Running,
        null,
        DevboxForegroundState.RequiresAction
      )
    )
    expect(needsYou.querySelector('path')).toBeTruthy()
  })

  it('spins while resuming, including a resume the server has not reported yet', () => {
    renderIcon(instance(DevboxInstanceStatus.Provisioning, 'resuming'))
    expect(screen.getByLabelText('Resuming')).toBeTruthy()

    const { container } = renderIcon(
      instance(DevboxInstanceStatus.Suspended),
      true
    )
    // nothing filled while it wakes
    expect(
      container.querySelector('[data-condition="resuming"] path')
    ).toBeNull()
    // waking chases a dash around the outline
    expect(
      container.querySelector('[data-condition="resuming"] [data-chase]')
    ).toBeTruthy()
  })
})
