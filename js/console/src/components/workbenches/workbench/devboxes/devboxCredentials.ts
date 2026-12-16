import {
  AgentCredentialFragment,
  AgentCredentialKind,
  AgentCredentialProvider,
  AgentCredentialStatus,
  DevboxAgentBillingFragment,
  DevboxAgentType,
  DevboxBillingMode,
  useAgentCredentialsQuery,
  useDeleteAgentCredentialMutation,
  useLinkAgentCredentialMutation,
  useSetDefaultAgentBillingMutation,
  useSetDevboxAgentBillingMutation,
  useWorkbenchDevboxesQuery,
} from 'generated/graphql'
import { AgentCredentialsDocument } from 'generated/graphql-documents'
import dayjs from 'dayjs'
import { useCallback } from 'react'
import { isNonNullable } from 'utils/isNonNullable'
import {
  agentsOf,
  DevboxBilling,
  DevboxStartBox,
  instanceBilling,
} from './devboxStartForm'
export const AI_SUBSCRIPTIONS_REL_PATH = 'ai-subscriptions'
export const AI_SUBSCRIPTIONS_ABS_PATH = `/profile/${AI_SUBSCRIPTIONS_REL_PATH}`

export type AgentCredential = AgentCredentialFragment

export type LinkAgentCredentialAttributes = {
  kind: AgentCredentialKind
  secret: string
  label?: string
  expiresAt?: string
  defaultBilling?: boolean
}

export type AgentCredentialsApi = {
  loading: boolean
  error?: Nullable<Error>
  credentials: AgentCredential[]
  link: (attrs: LinkAgentCredentialAttributes) => Promise<void>
  remove: (id: string) => Promise<void>
  setDefaultBilling: (
    provider: AgentCredentialProvider,
    enabled: boolean
  ) => Promise<void>
}

// v1 subscription plans: Claude plans power Claude Code, ChatGPT plans Codex
export const AGENT_PROVIDER: Partial<
  Record<DevboxAgentType, AgentCredentialProvider>
> = {
  [DevboxAgentType.Claude]: AgentCredentialProvider.Claude,
  [DevboxAgentType.Codex]: AgentCredentialProvider.Codex,
}

export const PROVIDER_PLAN: Record<AgentCredentialProvider, string> = {
  [AgentCredentialProvider.Agy]: 'Gemini API key',
  [AgentCredentialProvider.Claude]: 'Claude plan',
  [AgentCredentialProvider.Codex]: 'ChatGPT plan',
}

export function useAgentCredentials(): AgentCredentialsApi {
  const { data, loading, error } = useAgentCredentialsQuery({
    fetchPolicy: 'cache-and-network',
  })
  const refetchQueries = [{ query: AgentCredentialsDocument }]
  const [linkMutation] = useLinkAgentCredentialMutation({ refetchQueries })
  const [deleteMutation] = useDeleteAgentCredentialMutation({ refetchQueries })
  const [defaultMutation] = useSetDefaultAgentBillingMutation({
    refetchQueries,
  })

  return {
    loading: loading && !data,
    error,
    credentials: (data?.agentCredentials ?? []).filter(isNonNullable),
    link: async (attributes) => {
      await linkMutation({ variables: { attributes } })
    },
    remove: async (id) => {
      await deleteMutation({ variables: { id } })
    },
    setDefaultBilling: async (provider, enabled) => {
      await defaultMutation({ variables: { provider, enabled } })
    },
  }
}

export function useWorkbenchAllowsSubscriptions(
  workbenchId: Nullable<string>
): boolean {
  const { data } = useWorkbenchDevboxesQuery({
    variables: { id: workbenchId ?? '' },
    skip: !workbenchId,
  })
  return !!data?.workbench?.configuration?.devbox?.allowSubscriptionCredentials
}

// restarts one agent's ACP process on the AI proxy or the owner's subscription and resumes its threads
export function useSwitchBilling() {
  const [mutation] = useSetDevboxAgentBillingMutation()
  return useCallback(
    async (
      instanceId: string,
      agent: DevboxAgentType,
      billing: DevboxBilling = 'proxy'
    ) => {
      if (agent === DevboxAgentType.Agy || billing === 'api_key')
        throw new Error(
          'Choose Antigravity billing when starting a new devbox.'
        )
      await mutation({
        variables: {
          instanceId,
          attributes: {
            agent,
            billing:
              billing === 'subscription'
                ? DevboxBillingMode.Subscription
                : DevboxBillingMode.Proxy,
          },
        },
      })
    },
    [mutation]
  )
}

// the billing switches an instance's owner can make: subscription-billed agents back to the proxy, and the box's
// proxy-billed agents onto a linked plan when the workbench allows it
export function billingSwitches(
  instance: Parameters<typeof instanceBilling>[0] & {
    devbox?: Nullable<DevboxStartBox>
  },
  linked: DevboxAgentType[],
  allowed: boolean
): { agent: DevboxAgentType; to: DevboxBilling }[] {
  return agentsOf(instance.devbox).flatMap(({ type }) => {
    const to: Nullable<DevboxBilling> = !AGENT_PROVIDER[type]
      ? null
      : instanceBilling(instance, type) === 'subscription'
        ? 'proxy'
        : allowed && linked.includes(type)
          ? 'subscription'
          : null
    return to ? [{ agent: type, to }] : []
  })
}

// agents the owner could run on their own plan but hasn't linked one for: the workbench allows it, and the agent runs
// on the proxy now.  (Ones they have linked get a plain switch, see billingSwitches.)
export function attachablePlans(
  instance: Parameters<typeof billingSwitches>[0],
  linked: DevboxAgentType[],
  allowed: boolean
): DevboxAgentType[] {
  if (!allowed) return []
  return agentsOf(instance.devbox).flatMap(({ type }) =>
    AGENT_PROVIDER[type] &&
    instanceBilling(instance, type) !== 'subscription' &&
    !linked.includes(type)
      ? [type]
      : []
  )
}

// The start form's one "use my personal subscriptions" switch: which of the box's agents it puts on the owner's own
// plans (those with a linked plan), which stay on the AI proxy (no plan linked), and whether it starts on (a linked
// plan is marked default).
export function personalPlans(
  box: Parameters<typeof agentsOf>[0],
  credentials: AgentCredential[]
): {
  covered: DevboxAgentType[]
  uncovered: DevboxAgentType[]
  defaultOn: boolean
} {
  const linked = linkedAgentsFrom(credentials)
  const defaults = defaultBillingFrom(credentials)
  const agents = agentsOf(box)
    .map(({ type }) => type)
    .filter((type) => AGENT_PROVIDER[type])
  const covered = agents.filter((a) => linked.includes(a))
  return {
    covered,
    uncovered: agents.filter((a) => !linked.includes(a)),
    defaultOn: covered.some((a) => defaults[a] === 'subscription'),
  }
}

export const isUsableCredential = (
  c: Pick<AgentCredential, 'status' | 'expiresAt'>,
  now: Date = new Date()
) =>
  c.status === AgentCredentialStatus.Valid &&
  (!c.expiresAt || dayjs(c.expiresAt).isAfter(now))

export const linkedAgentsFrom = (credentials: AgentCredential[]) =>
  (Object.keys(AGENT_PROVIDER) as DevboxAgentType[]).filter((agent) =>
    credentials.some(
      (c) => c.provider === AGENT_PROVIDER[agent] && isUsableCredential(c)
    )
  )

// the start form's billing defaults: agents whose credential is marked default
export const defaultBillingFrom = (credentials: AgentCredential[]) =>
  Object.fromEntries(
    (Object.keys(AGENT_PROVIDER) as DevboxAgentType[]).flatMap((agent) =>
      credentials.some(
        (c) =>
          c.provider === AGENT_PROVIDER[agent] &&
          c.defaultBilling &&
          isUsableCredential(c)
      )
        ? [[agent, 'subscription' as const]]
        : []
    )
  )

export type GoogleAccount = {
  instanceId: string
  status: 'signed_in' | 'signed_out' | 'checking' | 'signing_in' | 'unknown'
  plan?: string
}

export function billingBadgeLabel(
  billing: Pick<DevboxAgentBillingFragment, 'agent' | 'billing'>,
  ownerName?: Nullable<string>,
  googleAccount?: Nullable<GoogleAccount>
) {
  if (billing.agent === DevboxAgentType.Agy) {
    if (billing.billing === DevboxBillingMode.ApiKey) return 'Gemini API key'
    if (billing.billing === DevboxBillingMode.Subscription) {
      if (googleAccount?.status === 'signed_out') return 'Google · Signed out'
      if (googleAccount?.status === 'checking')
        return 'Google · Checking sign-in'
      if (googleAccount?.status === 'signing_in') return 'Google · Signing in'
      if (googleAccount?.status === 'unknown') return 'Google · Not verified'
      if (googleAccount?.status !== 'signed_in')
        return 'Personal Google account'
      const owner = ownerName ? `${ownerName}'s` : 'your'
      const plan = googleAccount.plan
      if (plan === 'Free') return `On ${owner} free Google plan`
      return plan ? `On ${owner} ${plan} plan` : `On ${owner} Google account`
    }
  }
  const provider = billing.agent && AGENT_PROVIDER[billing.agent]
  if (billing.billing !== DevboxBillingMode.Subscription || !provider)
    return null
  return `On ${ownerName ? `${ownerName}'s` : 'a'} ${PROVIDER_PLAN[provider]}`
}

// agentConnections[].billing is a string ("proxy" or "subscription")
export const toBillingMode = (billing: Nullable<string>) =>
  billing?.toLowerCase() === 'api_key'
    ? DevboxBillingMode.ApiKey
    : billing?.toLowerCase().startsWith('subscription')
      ? DevboxBillingMode.Subscription
      : billing
        ? DevboxBillingMode.Proxy
        : null
