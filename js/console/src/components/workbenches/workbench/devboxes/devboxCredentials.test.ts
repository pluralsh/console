import {
  AgentCredentialProvider,
  AgentCredentialStatus,
  DevboxAgentFragment,
  DevboxAgentType,
  DevboxBillingMode,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  AgentCredential,
  attachablePlans,
  billingSwitches,
  personalPlans,
} from './devboxCredentials'

const agent = (type: DevboxAgentType) => ({ type }) as DevboxAgentFragment
const devbox = {
  id: 'box',
  name: 'box',
  agents: [
    agent(DevboxAgentType.Claude),
    agent(DevboxAgentType.Codex),
    agent(DevboxAgentType.Pi),
  ],
}

describe('billingSwitches', () => {
  it('offers linked plans for proxy-billed agents when the workbench allows', () => {
    expect(billingSwitches({ devbox }, [DevboxAgentType.Claude], true)).toEqual(
      [{ agent: DevboxAgentType.Claude, to: 'subscription' }]
    )
  })

  it('offers no plan when the workbench disallows subscriptions', () => {
    expect(
      billingSwitches({ devbox }, [DevboxAgentType.Claude], false)
    ).toEqual([])
  })

  it('always offers the proxy for subscription-billed agents', () => {
    const instance = {
      devbox,
      agentBilling: [
        {
          agent: DevboxAgentType.Codex,
          billing: DevboxBillingMode.Subscription,
        },
      ],
    }
    expect(billingSwitches(instance, [], false)).toEqual([
      { agent: DevboxAgentType.Codex, to: 'proxy' },
    ])
  })
})

describe('attachablePlans', () => {
  it('offers to attach a plan the workbench allows but the owner has not linked', () => {
    expect(attachablePlans({ devbox }, [], true)).toEqual([
      DevboxAgentType.Claude,
      DevboxAgentType.Codex,
    ])
    expect(attachablePlans({ devbox }, [DevboxAgentType.Claude], true)).toEqual(
      [DevboxAgentType.Codex]
    )
  })

  it('offers nothing when the workbench disallows plans, or the agent is already on one', () => {
    expect(attachablePlans({ devbox }, [], false)).toEqual([])
    const instance = {
      devbox,
      agentBilling: [
        {
          agent: DevboxAgentType.Claude,
          billing: DevboxBillingMode.Subscription,
        },
      ],
    }
    expect(attachablePlans(instance, [], true)).toEqual([DevboxAgentType.Codex])
  })
})

describe('personalPlans', () => {
  const credential = (
    provider: AgentCredentialProvider,
    defaultBilling = false
  ) =>
    ({
      id: provider,
      provider,
      status: AgentCredentialStatus.Valid,
      defaultBilling,
    }) as AgentCredential

  it('covers the agents with a linked plan, and leaves the rest on the proxy', () => {
    expect(
      personalPlans(devbox, [credential(AgentCredentialProvider.Claude)])
    ).toEqual({
      covered: [DevboxAgentType.Claude],
      uncovered: [DevboxAgentType.Codex],
      defaultOn: false,
    })
  })

  it('starts on when a linked plan is the default', () => {
    expect(
      personalPlans(devbox, [
        credential(AgentCredentialProvider.Claude),
        credential(AgentCredentialProvider.Codex, true),
      ])
    ).toEqual({
      covered: [DevboxAgentType.Claude, DevboxAgentType.Codex],
      uncovered: [],
      defaultOn: true,
    })
  })

  it('covers nothing without a linked plan', () => {
    expect(personalPlans(devbox, []).covered).toEqual([])
  })
})
