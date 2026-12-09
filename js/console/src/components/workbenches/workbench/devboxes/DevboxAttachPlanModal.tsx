import { Modal } from '@pluralsh/design-system'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { CaptionP } from 'components/utils/typography/Text'
import {
  LinkChatGpt,
  LinkClaude,
} from 'components/profile/ai-subscriptions/AiSubscriptions'
import { AgentCredentialProvider, DevboxAgentType } from 'generated/graphql'
import { useState } from 'react'
import {
  AGENT_PROVIDER,
  AgentCredentialsApi,
  PROVIDER_PLAN,
  useSwitchBilling,
} from './devboxCredentials'
import { agentLabel } from './devboxStartForm'

// links the owner's plan for one agent right from the instance, then moves that agent onto it: the same forms as the
// profile's AI subscriptions page, so there's one way to set a plan up
export function DevboxAttachPlanModal({
  instanceId,
  agent,
  api,
  onClose,
}: {
  instanceId: string
  agent: Nullable<DevboxAgentType>
  api: AgentCredentialsApi
  onClose: () => void
}) {
  const { popToast } = useSimpleToast()
  const switchBilling = useSwitchBilling()
  const [switching, setSwitching] = useState(false)
  const provider = agent ? AGENT_PROVIDER[agent] : undefined

  const onLinked = () => {
    if (!agent) return
    setSwitching(true)
    switchBilling(instanceId, agent, 'subscription')
      .then(() => {
        popToast({
          content: `${agentLabel(agent)} now runs on your ${provider ? PROVIDER_PLAN[provider] : 'plan'}`,
          severity: 'success',
        })
        onClose()
      })
      .catch((e) =>
        popToast({
          content: `Your plan is linked, but switching this instance failed: ${(e as Error).message}`,
          severity: 'danger',
        })
      )
      .then(() => setSwitching(false))
  }

  return (
    <Modal
      open={!!agent && !!provider}
      onClose={switching ? undefined : onClose}
      size="large"
      header={
        provider ? `Attach your ${PROVIDER_PLAN[provider]}` : 'Attach a plan'
      }
    >
      {agent && provider && (
        <>
          <CaptionP
            $color="text-light"
            css={{ marginBottom: 16 }}
          >
            This workbench lets you run {agentLabel(agent)} on your own{' '}
            {PROVIDER_PLAN[provider]} instead of the Plural AI proxy. Once it's
            linked, this instance's {agentLabel(agent)} agent restarts on it and
            resumes its open threads. You can manage linked plans in your
            profile under AI subscriptions.
          </CaptionP>
          {provider === AgentCredentialProvider.Claude ? (
            <LinkClaude
              api={api}
              onLinked={onLinked}
              bare
            />
          ) : (
            <LinkChatGpt
              api={api}
              onLinked={onLinked}
              bare
            />
          )}
          {switching && (
            <CaptionP
              $color="text-xlight"
              css={{ marginTop: 8 }}
            >
              Switching {agentLabel(agent)} to your plan…
            </CaptionP>
          )}
        </>
      )}
    </Modal>
  )
}
