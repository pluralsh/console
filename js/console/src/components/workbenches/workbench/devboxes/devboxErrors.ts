import { ApolloError } from '@apollo/client'
import {
  DevboxAgentType,
  DevboxEntityFragment,
  DevboxEntityType,
  DevboxThreadFragment,
} from 'generated/graphql'

export type DevboxErrorCode =
  | 'UNSUPPORTED'
  | 'CLUSTER_OFFLINE'
  | 'INSTANCE_STARTING'

export function devboxErrorCode(
  error: Nullable<ApolloError | Error>
): Nullable<DevboxErrorCode | string> {
  if (!error || !('graphQLErrors' in error)) return null
  for (const e of error.graphQLErrors ?? []) {
    const code = e.extensions?.code
    if (typeof code === 'string') return code
  }
  return null
}

export const isUnsupportedError = (error: Nullable<ApolloError | Error>) =>
  devboxErrorCode(error) === 'UNSUPPORTED'

export const isClusterOfflineError = (error: Nullable<ApolloError | Error>) =>
  devboxErrorCode(error) === 'CLUSTER_OFFLINE'

// the box is waking (a cold resume can take minutes) and the call gave up
// waiting: nothing failed, and the same call works once the box is running
export const isInstanceStartingError = (error: Nullable<ApolloError | Error>) =>
  devboxErrorCode(error) === 'INSTANCE_STARTING'

export type DevboxThreadErrorAction = 'switchToProxy' | 'relink' | 'googleLogin'

export type DevboxThreadErrorInfo = {
  title: string
  message?: string
  actions: DevboxThreadErrorAction[]
}

// the daemon maps plan-limit and auth failures to typed thread errors
// (`reason` is the devbox.v1 ErrorReason name)
export function describeThreadError(
  thread: Pick<DevboxThreadFragment, 'error' | 'billing' | 'agent'>,
  lastEntity?: DevboxEntityFragment
): Nullable<DevboxThreadErrorInfo> {
  const error = thread.error
  if (thread.agent === DevboxAgentType.Agy) {
    const key = thread.billing?.toLowerCase() === 'api_key'
    const personal = thread.billing?.toLowerCase() === 'subscription'
    const detail = error?.detail as { reason?: unknown } | undefined
    const reason = String(detail?.reason ?? error?.reason ?? '').toUpperCase()
    // agy 1.5.30 can finish with end_turn and a plain warning for a rejected request.
    // These are display hints only. Never trigger a credential or billing change from transcript text.
    const text =
      !error &&
      lastEntity?.settled &&
      lastEntity.type === DevboxEntityType.AgentMessage
        ? lastEntity.message?.content
            ?.map((block) => (block && 'text' in block ? block.text : ''))
            .join('')
        : undefined
    const googleError =
      key || personal
        ? text?.match(
            /^⚠ agent executor error: generating and executing: Error (400|401|402|403|429), .*$/m
          )
        : undefined
    const warning =
      googleError?.[1] ??
      text?.match(/^⚠ request failed \(code (401|402|403|429)\):/m)?.[1]
    if (
      reason.includes('AGENT_AUTH_FAILED') ||
      (key &&
        warning === '400' &&
        /API_KEY_INVALID|API key not valid/i.test(googleError?.[0] ?? '')) ||
      warning === '401' ||
      warning === '403'
    )
      return key
        ? {
            title: 'Gemini API access denied',
            message:
              'Check that your key can use this model. Relink it in AI subscriptions. If you removed it, link a new key and start a new instance.',
            actions: [],
          }
        : personal
          ? {
              title: 'Google account access denied',
              message:
                'Check your Google sign-in and model access, then retry.',
              actions: ['googleLogin'],
            }
          : {
              title:
                'Antigravity could not authenticate with the Plural AI proxy',
              message:
                'Ask your administrator to check the devbox proxy credentials and egress settings, then retry.',
              actions: [],
            }
    if (
      reason.includes('PLAN_LIMIT_REACHED') ||
      warning === '402' ||
      warning === '429'
    )
      return {
        title: key
          ? 'Gemini API quota reached'
          : personal
            ? 'Google account limit reached'
            : 'Plural AI proxy limit reached',
        message:
          key || personal
            ? 'Check your Google quota and retry when capacity is available.'
            : 'Check the workbench budget and provider quota, then retry when capacity is available.',
        actions: [],
      }
  }
  if (!error) return null
  const reason = `${error.reason ?? ''}`.toUpperCase()
  const message = (error.message as string) ?? undefined
  const onPlan = `${thread.billing ?? ''}`
    .toLowerCase()
    .startsWith('subscription')
  const plan = thread.agent === 'CODEX' ? 'ChatGPT plan' : 'Claude plan'

  if (reason.includes('PLAN_LIMIT_REACHED'))
    return {
      title: `${plan} limit reached`,
      message:
        message ??
        'Wait for the plan window to reset, or switch this agent to the Plural AI proxy.',
      actions: ['switchToProxy'],
    }
  if (reason.includes('AGENT_AUTH_FAILED'))
    return {
      title: onPlan
        ? `${plan} credential expired or revoked`
        : 'Agent authentication failed',
      message:
        message ??
        (thread.agent === 'CODEX'
          ? 'Relink a dedicated ChatGPT login, or switch to the Plural AI proxy meanwhile.'
          : 'Run `claude setup-token` and relink, or switch to the Plural AI proxy meanwhile.'),
      actions: onPlan ? ['switchToProxy', 'relink'] : [],
    }
  if (reason.includes('CREDENTIALS_UNAVAILABLE'))
    return {
      title: 'Credentials unavailable',
      message:
        message ?? "Console couldn't refresh this instance's credentials.",
      actions: [],
    }
  return { title: 'The agent reported an error', message, actions: [] }
}
