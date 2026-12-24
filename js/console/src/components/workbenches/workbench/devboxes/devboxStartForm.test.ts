import {
  AiProvider,
  DevboxAgentFragment,
  DevboxAgentType,
  DevboxAutonomy,
  DevboxBillingMode,
  DevboxProbeStatus,
  DevboxStatus,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import {
  agentLabel,
  agentsOf,
  billedToProxy,
  DevboxStartBox,
  defaultStartValues,
  dropProxyAuto,
  hasStartErrors,
  instanceBilling,
  isProxyBilled,
  modelDisplayName,
  defaultModelOf,
  modelDisplayNameOf,
  modelsOf,
  proxyModelOf,
  reconcileStartValues,
  toInstanceAttributes,
  validateStartValues,
} from './devboxStartForm'

const claude: DevboxAgentFragment = {
  type: DevboxAgentType.Claude,
  default: true,
  probeStatus: DevboxProbeStatus.Ok,
  defaultModel: 'sonnet',
  models: [
    { id: 'sonnet', name: 'Sonnet' },
    { id: 'opus', name: 'Opus' },
  ],
} as DevboxAgentFragment

const codex: DevboxAgentFragment = {
  type: DevboxAgentType.Codex,
  probeStatus: DevboxProbeStatus.Missing,
  models: [],
} as DevboxAgentFragment

const box: DevboxStartBox = {
  id: 'box-1',
  name: 'web',
  status: DevboxStatus.Ready,
  allowedRepositories: ['https://github.com/acme/web.git'],
  agents: [claude, codex],
}

describe('devbox start form', () => {
  it('only offers Antigravity after a successful probe on a full runner with proxy models', () => {
    const agy = { ...claude, type: DevboxAgentType.Agy }
    const full = { default: DevboxAutonomy.Full, max: DevboxAutonomy.Full }
    const runner = { ...box, agents: [agy], autonomy: full }
    expect(agentLabel(agy.type)).toBe('Antigravity CLI')
    expect(agentsOf(runner)).toEqual([agy])
    expect(agentsOf({ ...runner, autonomy: null })).toEqual([])
    expect(agentsOf({ ...runner, agents: [{ ...agy, models: [] }] })).toEqual(
      []
    )
    for (const probeStatus of [
      DevboxProbeStatus.Failed,
      DevboxProbeStatus.Pending,
      DevboxProbeStatus.Missing,
    ]) {
      expect(
        agentsOf({ ...runner, agents: [{ ...agy, probeStatus }] })
      ).toEqual([])
    }
  })

  it('keeps native account and API key billing distinct from proxy defaults', () => {
    const agent = DevboxAgentType.Agy
    const agy = {
      ...claude,
      type: agent,
      models: [],
      subscriptionModels: [{ id: 'gemini-a', name: 'A' }],
    }
    const runner = {
      ...box,
      agents: [agy],
      autonomy: { default: DevboxAutonomy.Full, max: DevboxAutonomy.Full },
    }
    expect(agentsOf(runner, 'proxy')).toEqual([])
    expect(agentsOf(runner, 'subscription')).toEqual([agy])
    expect(agentsOf(runner, 'api_key')).toEqual([agy])
    expect(
      defaultStartValues({ ...runner, agents: [agy, claude] }, []).agent
    ).toBe(DevboxAgentType.Claude)
    for (const [mode, billing] of [
      ['api_key', DevboxBillingMode.ApiKey],
      ['subscription', DevboxBillingMode.Subscription],
    ] as const) {
      const values = defaultStartValues(runner, [], { [agent]: mode })
      expect(values.model).toBe('gemini-a')
      const instance = toInstanceAttributes(values)
      expect(instance.agentBilling).toEqual([{ agent, billing }])
      expect(instanceBilling(instance, agent)).toBe(mode)
      expect(isProxyBilled(instance, agent)).toBe(false)
    }
    expect(
      validateStartValues(defaultStartValues(runner, []), runner).model
    ).toBeTruthy()
  })

  it('defaults to the catalog default agent, model and allowed repos', () => {
    const values = defaultStartValues(box, [
      'git@github.com:acme/web.git',
      'https://github.com/acme/other',
    ])
    expect(values).toMatchObject({
      devboxId: 'box-1',
      agent: DevboxAgentType.Claude,
      model: 'sonnet',
      repositories: ['git@github.com:acme/web.git'],
    })
    expect(hasStartErrors(validateStartValues(values, box))).toBe(false)
  })

  it("keeps billing only for the box's agents", () => {
    const values = defaultStartValues(box, [], {
      [DevboxAgentType.Claude]: 'subscription',
      [DevboxAgentType.Pi]: 'subscription',
    })
    expect(values.billing).toEqual({
      [DevboxAgentType.Claude]: 'subscription',
    })
  })

  it('drops a picked auto autonomy once the agent bills to the proxy', () => {
    const values = {
      ...defaultStartValues(box, []),
      configOptions: { autonomy: 'auto', effort: 'auto' },
      billing: { [DevboxAgentType.Claude]: 'subscription' as const },
    }
    expect(dropProxyAuto(values, 'autonomy')).toBe(values)
    const proxied = dropProxyAuto(
      { ...values, billing: { [DevboxAgentType.Claude]: 'proxy' as const } },
      'autonomy'
    )
    expect(proxied.configOptions).toEqual({ effort: 'auto' })
    expect(
      dropProxyAuto(
        { ...values, billing: { [DevboxAgentType.Claude]: 'proxy' as const } },
        'autonomy',
        null,
        true
      ).configOptions
    ).toEqual({ autonomy: 'auto', effort: 'auto' })
    expect(
      billedToProxy(
        { ...values, billing: {} },
        { [DevboxAgentType.Claude]: 'subscription' }
      )
    ).toBe(false)
  })

  describe('a floating default alias', () => {
    const alias = {
      id: 'default',
      name: 'Default (recommended)',
      description: 'Opus 5.5 · Most capable for complex work',
    }
    const opus = {
      id: 'opus',
      name: 'Opus',
      description: 'Opus 5.5 · Most capable for complex work',
    }
    const sonnet = {
      id: 'sonnet',
      name: 'Sonnet',
      description: 'Sonnet 5.5 · Best for everyday tasks',
    }
    const plan = (models: (typeof alias)[]) =>
      ({
        ...claude,
        subscriptionDefaultModel: 'default',
        subscriptionModels: models,
      }) as DevboxAgentFragment

    it('pins a new session or instance to the model it resolves to', () => {
      const agent = plan([alias, sonnet, opus])
      expect(modelsOf(agent, 'subscription').map((m) => m.id)).toEqual([
        'sonnet',
        'opus',
      ])
      expect(defaultModelOf(agent, 'subscription')).toBe('opus')
      const pinnedBox = { ...box, agents: [agent] }
      const values = defaultStartValues(pinnedBox, [], {
        [DevboxAgentType.Claude]: 'subscription',
      })
      expect(values.model).toBe('opus')
      expect(hasStartErrors(validateStartValues(values, pinnedBox))).toBe(false)
    })

    it('stays offered when the list has nothing to pin it to', () => {
      const agent = plan([alias, sonnet])
      expect(modelsOf(agent, 'subscription').map((m) => m.id)).toEqual([
        'default',
        'sonnet',
      ])
      expect(defaultModelOf(agent, 'subscription')).toBe('default')
    })

    it('still names a session already on it', () => {
      expect(modelDisplayNameOf(plan([alias, opus]), 'default')).toBe(
        'Default (Opus 5.5)'
      )
    })
  })

  it('offers the proxy models, or the probed ones on a subscription', () => {
    const proxied = {
      ...claude,
      defaultModel: 'anthropic/claude-sonnet-4-5',
      models: [{ id: 'anthropic/claude-sonnet-4-5' }, { id: 'openai/gpt-5' }],
      subscriptionDefaultModel: 'sonnet',
      subscriptionModels: claude.models,
    } as DevboxAgentFragment
    const proxyBox = { ...box, agents: [proxied] }
    expect(modelsOf(proxied).map((m) => m.id)).toEqual([
      'anthropic/claude-sonnet-4-5',
      'openai/gpt-5',
    ])
    expect(defaultStartValues(proxyBox, []).model).toBe(
      'anthropic/claude-sonnet-4-5'
    )
    const subscribed = defaultStartValues(proxyBox, [], {
      [DevboxAgentType.Claude]: 'subscription',
    })
    expect(subscribed.model).toBe('sonnet')
    expect(hasStartErrors(validateStartValues(subscribed, proxyBox))).toBe(
      false
    )
    expect(
      validateStartValues({ ...subscribed, model: 'openai/gpt-5' }, proxyBox)
        .model
    ).toMatch(/isn't in the agent's catalog/)
  })

  it('requires a box unless restoring a snapshot', () => {
    const values = defaultStartValues(null, [])
    expect(validateStartValues(values, null).devboxId).toBe('Pick a box')
    expect(
      validateStartValues({ ...values, snapshotId: 'snap' }, null)
    ).toEqual({})
  })

  it('rejects agents, models and repos outside the catalog', () => {
    const values = defaultStartValues(box, [])
    expect(
      validateStartValues({ ...values, model: 'gpt-5' }, box).model
    ).toMatch(/isn't in the agent's catalog/)
    expect(
      validateStartValues({ ...values, agent: DevboxAgentType.Gemini }, box)
        .agent
    ).toMatch(/doesn't offer/)
    expect(
      validateStartValues({ ...values, agent: DevboxAgentType.Codex }, box)
        .agent
    ).toMatch(/isn't installed/)
    expect(
      validateStartValues(
        { ...values, repositories: ['https://github.com/acme/other'] },
        box
      ).repositories
    ).toMatch(/Not allowed/)
    expect(
      validateStartValues(values, { ...box, status: DevboxStatus.Pending })
        .devboxId
    ).toMatch(/isn't ready/)
  })

  it('re-derives agent and model when the box changes', () => {
    const values = {
      ...defaultStartValues(box, []),
      model: 'opus',
    }
    const other: DevboxStartBox = {
      id: 'box-2',
      name: 'api',
      agents: [{ ...codex, probeStatus: DevboxProbeStatus.Ok, default: true }],
    }
    expect(reconcileStartValues(values, box).model).toBe('opus')
    expect(reconcileStartValues(values, other)).toMatchObject({
      devboxId: 'box-2',
      agent: DevboxAgentType.Codex,
      model: null,
    })
  })

  it('maps values to instance attributes with per-agent billing', () => {
    expect(
      toInstanceAttributes({
        ...defaultStartValues(box, []),
        name: '  my box ',
        configOptions: { effort: 'high', empty: '' },
        billing: {
          [DevboxAgentType.Claude]: 'subscription',
          [DevboxAgentType.Codex]: 'proxy',
        },
      })
    ).toEqual({
      devboxId: 'box-1',
      name: 'my box',
      agent: DevboxAgentType.Claude,
      model: 'sonnet',
      repositories: [],
      configOptions: [{ configId: 'effort', value: 'high' }],
      agentBilling: [
        {
          agent: DevboxAgentType.Claude,
          billing: DevboxBillingMode.Subscription,
        },
        { agent: DevboxAgentType.Codex, billing: DevboxBillingMode.Proxy },
      ],
    })
  })
})

describe('modelDisplayName', () => {
  it('names an alias as the default, with the model it points at', () => {
    expect(
      modelDisplayName({
        id: 'default',
        name: 'Default (recommended)',
        description: 'Opus 4.5 · Most capable for complex work',
      })
    ).toBe('Default (Opus 4.5)')
    expect(
      modelDisplayName({
        id: 'default',
        name: 'Default (recommended)',
        description: 'Use the default model (currently Sonnet 4.5) · $3/$15',
      })
    ).toBe('Default (Sonnet 4.5)')
  })

  // otherwise a new session started on the default reads as one on Opus in the
  // composer, then shows as "Default" once it's running
  it('never names the default like the model it points at', () => {
    const models = [
      {
        id: 'default',
        name: 'Default (recommended)',
        description: 'Opus 5.5 · Most capable for complex work',
      },
      {
        id: 'opus',
        name: 'Opus',
        description: 'Opus 5.5 · Most capable for complex work',
      },
    ]
    expect(models.map(modelDisplayName)).toEqual([
      'Default (Opus 5.5)',
      'Opus 5.5',
    ])
  })

  it('adds the version a named model describes', () => {
    expect(
      modelDisplayName({
        id: 'sonnet',
        name: 'Sonnet',
        description: 'Sonnet 4.5 · Best for everyday tasks',
      })
    ).toBe('Sonnet 4.5')
  })

  it('keeps names it cannot resolve', () => {
    expect(modelDisplayName({ id: 'gpt-5', name: 'GPT-5' })).toBe('GPT-5')
    expect(modelDisplayName({ id: 'default', name: 'Default' })).toBe('Default')
    expect(
      modelDisplayName({
        id: 'opus',
        name: 'Opus',
        description: 'For the hardest problems',
      })
    ).toBe('Opus')
  })

  it('shows a proxy model by its slug, not the alias it matched', () => {
    expect(
      modelDisplayName({
        id: 'bedrock/us.anthropic.claude-opus-4-5-v1:0',
        name: 'Opus',
        description: 'Opus 4.5 · Most capable',
      })
    ).toBe('us.anthropic.claude-opus-4-5-v1:0')
  })
})

describe('proxyModelOf', () => {
  it('splits an AI proxy id into provider and slug', () => {
    expect(proxyModelOf('openai/gpt-5')).toEqual({
      provider: AiProvider.Openai,
      slug: 'gpt-5',
    })
    expect(proxyModelOf('plural/anthropic/claude-sonnet-4-5')).toEqual({
      provider: AiProvider.Anthropic,
      slug: 'claude-sonnet-4-5',
    })
  })

  it('ignores agent aliases and unknown prefixes', () => {
    expect(proxyModelOf('opus')).toBeNull()
    expect(proxyModelOf('acme/model')).toBeNull()
    expect(proxyModelOf(null)).toBeNull()
  })
})
