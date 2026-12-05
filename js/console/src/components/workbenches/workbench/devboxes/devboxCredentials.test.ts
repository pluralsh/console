import {
  DevboxAgentFragment,
  DevboxAgentType,
  DevboxBillingMode,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import { billingSwitches } from './devboxCredentials'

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
