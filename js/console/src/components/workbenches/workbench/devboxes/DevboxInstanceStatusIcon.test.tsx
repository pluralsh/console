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

  it("flags a box needing review the daemon can't report, e.g. a workbench MCP approval", () => {
    expect(
      instanceCondition({
        ...instance(DevboxInstanceStatus.Running),
        needsReview: true,
      })
    ).toBe('needsYou')
    // but not one that's no longer live
    expect(
      instanceCondition({
        ...instance(DevboxInstanceStatus.Suspended),
        needsReview: true,
      })
    ).toBe('suspended')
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
    expect(suspended.querySelectorAll('path, circle')).toHaveLength(1)
    expect(
      suspended.querySelector('circle')?.getAttribute('stroke-dasharray')
    ).toBeTruthy()

    // ended, stopped or completed: filled
    for (const status of [
      DevboxInstanceStatus.Cancelled,
      DevboxInstanceStatus.Completed,
    ]) {
      const { container } = renderIcon(instance(status))
      expect(container.querySelectorAll('circle')).toHaveLength(2)
    }

    const { container: running } = renderIcon(
      instance(DevboxInstanceStatus.Running)
    )
    expect(running.querySelectorAll('circle')).toHaveLength(2)

    const { container: needsYou } = renderIcon(
      instance(
        DevboxInstanceStatus.Running,
        null,
        DevboxForegroundState.RequiresAction
      )
    )
    expect(needsYou.querySelector('path')).toBeTruthy()
  })

  it('shows a spinner while resuming, including a resume the server has not reported yet', () => {
    renderIcon(instance(DevboxInstanceStatus.Provisioning, 'resuming'))
    expect(screen.getByLabelText('Resuming')).toBeTruthy()

    const { container } = renderIcon(
      instance(DevboxInstanceStatus.Suspended),
      true
    )
    // waking states use the standard spinner rather than a glyph
    const resumingIcon = container.querySelector('[data-condition="resuming"]')
    expect(resumingIcon).toBeTruthy()
    expect(resumingIcon?.querySelector('svg')).toBeNull()
  })
})
