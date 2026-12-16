import { styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import {
  DevboxForegroundState,
  DevboxInstanceStatus,
  IssueStatus,
  WorkbenchJobStatus,
} from 'generated/graphql'
import { AgentTodoIcon } from 'components/ai/common/AgentTodosTimeline'
import { IssueStatusGlyph } from 'components/workbenches/common/IssueStatusGlyph'
import { ReactElement } from 'react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { JobStatusIcon } from '../WorkbenchJobsGroupedList'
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

  it('uses the icons issues, agent to-dos and jobs have', () => {
    const html = (ui: ReactElement) =>
      render(
        <ThemeProvider theme={styledThemeDark}>{ui}</ThemeProvider>
      ).container.querySelector('svg')?.outerHTML
    const todo = (state: 'done' | 'notStarted') => (
      <AgentTodoIcon
        state={state}
        size={14}
      />
    )

    const expected: [DevboxInstanceStatus, ReactElement][] = [
      [DevboxInstanceStatus.Provisioning, todo('notStarted')],
      [
        DevboxInstanceStatus.Running,
        <IssueStatusGlyph status={IssueStatus.InProgress} />,
      ],
      [DevboxInstanceStatus.Completed, todo('done')],
      [
        DevboxInstanceStatus.Suspended,
        <JobStatusIcon status={WorkbenchJobStatus.Paused} />,
      ],
      [
        DevboxInstanceStatus.Cancelled,
        <JobStatusIcon status={WorkbenchJobStatus.Cancelled} />,
      ],
      [
        DevboxInstanceStatus.Failed,
        <JobStatusIcon status={WorkbenchJobStatus.Failed} />,
      ],
    ]
    for (const [status, icon] of expected) {
      const shown = html(
        <DevboxInstanceStatusIcon instance={instance(status)} />
      )
      expect(shown).toBeTruthy()
      expect(shown).toBe(html(icon))
    }
  })

  it('shows resuming, including a resume the server has not reported yet', () => {
    renderIcon(instance(DevboxInstanceStatus.Provisioning, 'resuming'))
    expect(screen.getByLabelText('Resuming')).toBeTruthy()

    const { container } = renderIcon(
      instance(DevboxInstanceStatus.Suspended),
      true
    )
    expect(container.querySelector('[data-condition="resuming"]')).toBeTruthy()
  })
})
