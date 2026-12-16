import {
  DevboxAgentType,
  DevboxBillingMode,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import {
  billingBadges,
  instanceDetails,
  instanceUptime,
} from './DevboxInstanceHeader'

const now = new Date('2026-11-20T12:00:00Z')

const instance = {
  id: 'inst-1',
  status: DevboxInstanceStatus.Running,
  awakeSince: '2026-11-20T09:45:00Z',
  runningThreads: 2,
  waitingThreads: 0,
  viewerCount: 1,
  repositories: ['https://github.com/pluralsh/console.git'],
  imageDigest: 'ghcr.io/pluralsh/devbox-fat@sha256:abcdef0123456789abcdef',
  snapshot: { id: 'snap-1', name: 'before-refactor' },
  devbox: {
    name: 'devbox',
    resources: { cpu: 4, memory: '16Gi', disk: '50Gi' },
    image: 'ghcr.io/pluralsh/devbox-fat:0.6.2',
    cluster: { id: 'c1', name: 'prod-us' },
  },
} as unknown as DevboxInstanceFragment

const asMap = (i: DevboxInstanceFragment) =>
  Object.fromEntries(instanceDetails(i).map((d) => [d.label, d.value]))

describe('instanceDetails', () => {
  it('summarizes its work', () => {
    expect(asMap(instance)).toEqual({
      Threads: '2 running',
      'From snapshot': 'before-refactor',
    })
  })

  it('drops idle threads', () => {
    expect(asMap({ ...instance, runningThreads: 0 }).Threads).toBeUndefined()
  })
})

describe('instanceUptime', () => {
  it('shows how long a live instance has been up', () => {
    expect(instanceUptime(instance, now)).toMatchObject({
      label: 'Up',
      value: '2h 15m',
    })
  })

  it('shows when a suspended instance went to sleep instead', () => {
    expect(
      instanceUptime(
        {
          ...instance,
          status: DevboxInstanceStatus.Suspended,
          suspendedAt: '2026-11-20T11:00:00Z',
        },
        now
      )?.label
    ).toBe('Suspended')
  })
})

describe('billingBadges', () => {
  const billed = {
    user: { name: 'Sam' },
    agentBilling: [
      {
        agent: DevboxAgentType.Claude,
        billing: DevboxBillingMode.Subscription,
      },
      { agent: DevboxAgentType.Codex, billing: DevboxBillingMode.Proxy },
    ],
  } as unknown as DevboxInstanceFragment

  it("shows only the current agent's plan", () => {
    expect(billingBadges(billed, DevboxAgentType.Codex)).toEqual([])
    expect(billingBadges(billed, DevboxAgentType.Claude)).toEqual([
      "On Sam's Claude plan",
    ])
  })

  it('shows the proxy for Antigravity even when only another plan is listed', () => {
    expect(billingBadges(billed, DevboxAgentType.Agy)).toEqual([
      'Plural AI proxy',
    ])
  })

  it('shows every agent when none is current', () => {
    expect(billingBadges(billed)).toEqual(["On Sam's Claude plan"])
  })
})

it('labels Antigravity by the explicit billing selection', () => {
  const agent = DevboxAgentType.Agy
  for (const [billing, label] of [
    [DevboxBillingMode.Subscription, 'Personal Google account'],
    [DevboxBillingMode.ApiKey, 'Gemini API key'],
  ] as const) {
    expect(
      billingBadges({ ...instance, agentBilling: [{ agent, billing }] }, agent)
    ).toEqual([label])
  }
})

it('names the devbox owner and only a confirmed Google plan', () => {
  const agent = DevboxAgentType.Agy
  const personal = {
    ...instance,
    user: { name: 'Sam' },
    agentBilling: [{ agent, billing: DevboxBillingMode.Subscription }],
  } as DevboxInstanceFragment
  const signedIn = { instanceId: instance.id, status: 'signed_in' } as const
  expect(
    billingBadges(personal, agent, { ...signedIn, plan: 'Google AI Ultra' })
  ).toEqual(["On Sam's Google AI Ultra plan"])
  expect(
    billingBadges(personal, agent, { ...signedIn, plan: 'Google AI Plus' })
  ).toEqual(["On Sam's Google AI Plus plan"])
  expect(billingBadges(personal, agent, signedIn)).toEqual([
    "On Sam's Google plan",
  ])
  expect(
    billingBadges(personal, agent, { ...signedIn, status: 'signed_out' })
  ).toEqual(['Google · Signed out'])
})
