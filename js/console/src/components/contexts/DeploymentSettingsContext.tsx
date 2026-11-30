import {
  AvailableModel,
  AiProvider,
  DeploymentSettingsFragment,
  LogDriver,
  ModelDefault,
  useDeploymentSettingsQuery,
  WorkbenchJobModelAttributes,
} from 'generated/graphql'
import { createContext, ReactNode, use, useMemo } from 'react'

import {
  modelDefaultForProvider,
  ModelDefaultsByProvider,
} from '../settings/ai/aiModelRoutingUtils'
import { isValidURL } from '../../utils/url'

const POLL_INTERVAL = 60 * 1000

const DeploymentSettingsContext = createContext<{
  data: Nullable<DeploymentSettingsFragment>
  defaultModels: Nullable<Array<Nullable<ModelDefault>>>
  availableModels: Nullable<Array<Nullable<AvailableModel>>>
  loading: boolean
}>({ data: null, defaultModels: null, availableModels: null, loading: false })

export function useDeploymentSettings(): Partial<DeploymentSettingsFragment> {
  const { data } = use(DeploymentSettingsContext)

  return data || ({} as Partial<DeploymentSettingsFragment>)
}

export function useLoadingDeploymentSettings() {
  const { loading, data } = use(DeploymentSettingsContext)

  return loading && !data
}

/**
 * Returns AI model metadata for the current deployment settings.
 *
 * @returns {{
 *   loading: boolean
 *   default: Nullable<ModelDefault>
 *   available: ModelDefault[]
 *   defaultsByProvider: Partial<Record<AiProvider, ModelDefault>>
 * }}
 *
 * Hook result with:
 * - `available`: one provider-level effective model default per configured
 *   provider returned by `availableModels`, using runtime settings first and
 *   static `defaultModels` only as fallback.
 * - `default`: the provider-level effective model default for
 *   `deploymentSettings.ai.provider`, selected from `available`.
 * - `defaultsByProvider`: the static per-provider fallback defaults from
 *   `defaultModels`.
 */
export function useAiModels(): {
  loading: boolean
  default: Nullable<ModelDefault>
  available: ModelDefault[]
  defaultsByProvider: Partial<Record<AiProvider, ModelDefault>>
} {
  const { loading, data, availableModels, defaultModels } = use(
    DeploymentSettingsContext
  )

  return useMemo(() => {
    const defaultsByProvider = Object.fromEntries(
      (defaultModels ?? [])
        .filter((modelDefault): modelDefault is ModelDefault => {
          return !!modelDefault?.provider
        })
        .map((modelDefault) => [modelDefault.provider, modelDefault])
    ) as ModelDefaultsByProvider
    const availableModelDefaultsByProvider = new Map<AiProvider, ModelDefault>()

    availableModels?.forEach((option) => {
      const provider = option?.provider
      if (!provider || availableModelDefaultsByProvider.has(provider)) return

      const providerDefault = modelDefaultForProvider(
        provider,
        data?.ai,
        defaultsByProvider
      )
      if (!providerDefault) return

      availableModelDefaultsByProvider.set(provider, providerDefault)
    })
    const availableModelDefaults = Array.from(
      availableModelDefaultsByProvider.values()
    )
    const defaultProvider = data?.ai?.provider
    const defaultModel =
      availableModelDefaults.find(({ provider }) => {
        return provider === defaultProvider
      }) ?? null

    return {
      loading: loading && (!availableModels || !defaultModels),
      default: defaultModel,
      available: availableModelDefaults,
      defaultsByProvider,
    }
  }, [data, availableModels, defaultModels, loading])
}

export function useAvailableAiModelOptions(): WorkbenchJobModelAttributes[] {
  const { availableModels } = use(DeploymentSettingsContext)

  return useMemo(() => {
    const seen = new Set<string>()

    return (availableModels ?? []).flatMap((option) => {
      const provider = option?.provider
      const model = option?.model?.trim()
      if (!provider || !model) return []

      const key = `${provider}:${model}`
      if (seen.has(key)) return []

      seen.add(key)

      return [{ provider, model }]
    })
  }, [availableModels])
}

export function useLogsEnabled() {
  const ctx = useDeploymentSettings()

  return !!ctx?.logging?.enabled
}

/** Whether the log store can filter and group by level, eg loki's detected_level. */
export function useLogLevelsEnabled() {
  const ctx = useDeploymentSettings()

  return !!(ctx?.logging?.enabled && ctx.logging.levels)
}

/** Whether the log store is loki-compatible (loki or victoria logs). */
export function useLogsLokiLike() {
  const ctx = useDeploymentSettings()
  const driver = ctx?.logging?.driver

  return driver === LogDriver.Loki || driver === LogDriver.Victoria
}

export function useMetricsEnabled() {
  const ctx = useDeploymentSettings()

  return isValidURL(ctx?.prometheusConnection?.host ?? '')
}

export function useAIEnabled() {
  const ctx = useDeploymentSettings()

  return ctx.ai?.enabled
}

export function useVectorStoreEnabled() {
  const ctx = useDeploymentSettings()

  return ctx.ai?.vectorStore?.enabled
}

export function useLatestK8sVsn() {
  const ctx = useDeploymentSettings()

  return ctx.latestK8sVsn
}

export function useOnboarded() {
  const { data, loading } = use(DeploymentSettingsContext)
  return data?.onboarded === true || loading // don't show popup if still loading settings
}

export function DeploymentSettingsProvider({
  children,
}: {
  children: ReactNode
}) {
  const { data, loading } = useDeploymentSettingsQuery({
    pollInterval: POLL_INTERVAL,
    fetchPolicy: 'cache-and-network',
    errorPolicy: 'all',
  })

  const providerValue = useMemo(
    () => ({
      data: data?.deploymentSettings,
      defaultModels: data?.defaultModels,
      availableModels: data?.availableModels,
      loading,
    }),
    [
      data?.availableModels,
      data?.defaultModels,
      data?.deploymentSettings,
      loading,
    ]
  )

  return (
    <DeploymentSettingsContext value={providerValue}>
      {children}
    </DeploymentSettingsContext>
  )
}
