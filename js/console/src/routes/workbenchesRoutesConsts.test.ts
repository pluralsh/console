import { AgentRunnerType, AgentRunStatus } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  AI_AGENT_RUN_BACK_LABEL_PARAM,
  AI_AGENT_RUN_BACK_SOURCE_PARAM,
  AI_AGENT_RUN_BACK_TO_PARAM,
} from 'routes/aiRoutesConsts'
import {
  getAgentRunThreadPath,
  shouldOpenAgentRunThread,
  getWorkbenchLaunchAbsPath,
  WORKBENCH_LAUNCH_BACK_SOURCE,
} from './workbenchesRoutesConsts'

describe('getAgentRunThreadPath', () => {
  const boundRun = {
    runnerType: AgentRunnerType.Devbox,
    devboxWorkbenchId: 'wb',
    devboxInstanceId: 'box',
    devboxInstanceSessionId: 'thread',
  }

  it('opens the bound Console thread', () => {
    expect(getAgentRunThreadPath(boundRun)).toBe(
      '/workbenches/wb/devboxes/instances/box?thread=thread'
    )
  })

  it('keeps failure and cancellation details visible and respects explicit summary navigation', () => {
    expect(shouldOpenAgentRunThread(AgentRunStatus.Failed, null)).toBe(false)
    expect(shouldOpenAgentRunThread(AgentRunStatus.Cancelled, null)).toBe(false)
    expect(shouldOpenAgentRunThread(AgentRunStatus.Running, 'summary')).toBe(
      false
    )
    expect(shouldOpenAgentRunThread(AgentRunStatus.Successful, null)).toBe(true)
  })

  it('keeps the run view during provisioning or without workbench access', () => {
    expect(
      getAgentRunThreadPath({ ...boundRun, devboxInstanceSessionId: null })
    ).toBeNull()
    expect(
      getAgentRunThreadPath({ ...boundRun, devboxWorkbenchId: null })
    ).toBeNull()
  })
})

describe('getWorkbenchLaunchAbsPath', () => {
  it('returns the workbench path when no return target is provided', () => {
    expect(getWorkbenchLaunchAbsPath({ workbenchId: 'wb-1' })).toBe(
      '/workbenches/wb-1'
    )
  })

  it('attaches return query params for the send-to-workbench flow', () => {
    const path = getWorkbenchLaunchAbsPath({
      workbenchId: 'wb-1',
      backTo: '/stacks/abc/insights',
      backLabel: 'Insights',
    })
    const [pathname, query] = path.split('?')
    const params = new URLSearchParams(query)

    expect(pathname).toBe('/workbenches/wb-1')
    expect(params.get(AI_AGENT_RUN_BACK_SOURCE_PARAM)).toBe(
      WORKBENCH_LAUNCH_BACK_SOURCE
    )
    expect(params.get(AI_AGENT_RUN_BACK_TO_PARAM)).toBe('/stacks/abc/insights')
    expect(params.get(AI_AGENT_RUN_BACK_LABEL_PARAM)).toBe('Insights')
  })
})
