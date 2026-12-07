import { Button, Flex, FormField, Input } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Body1P } from 'components/utils/typography/Text'
import {
  useCreateScmWebhookMutation,
  useScmConnectionSuspenseQuery,
} from 'generated/graphql'
import { useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import styled, { useTheme } from 'styled-components'
import { ManualSetup, PLURAL_SCM_CONNECTION } from './ManualGitSetup'

// Set while the webhook prompt that follows creating the connection is open, so the setup card stays up for it
// even though source control now reads as connected.
export const SCM_WEBHOOK_PARAM = 'scm_webhook'

// Onboarding's source control step: the canonical GitHub connection (named plural), created from the user's own
// token, then an optional webhook so Plural hears about pushes and PRs.
export function GitHubSetupStep() {
  const { colors } = useTheme()
  const [params, setParams] = useSearchParams()
  const webhookPending = params.has(SCM_WEBHOOK_PARAM)
  const setWebhookPending = (pending: boolean) =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev)
        if (pending) next.set(SCM_WEBHOOK_PARAM, '1')
        else next.delete(SCM_WEBHOOK_PARAM)
        return next
      },
      { replace: true }
    )
  const [owner, setOwner] = useState('')

  const { data, error: scmConnectionError } = useScmConnectionSuspenseQuery({
    variables: { name: PLURAL_SCM_CONNECTION },
    fetchPolicy: 'cache-and-network',
  })

  const [createWebhook, { loading: webhookLoading, error: webhookError }] =
    useCreateScmWebhookMutation({
      variables: { connectionId: data.scmConnection?.id ?? '', owner },
      onCompleted: () => setWebhookPending(false),
    })

  if (scmConnectionError) return <GqlError error={scmConnectionError} />

  if (webhookPending && data.scmConnection)
    return (
      <WebhookFormSC
        onSubmit={(e) => {
          e.preventDefault()
          createWebhook()
        }}
      >
        {webhookError && <GqlError error={webhookError} />}
        <Body1P>
          Please provide the GitHub organization or repository slug so Plural
          can create a webhook to listen for updates.
        </Body1P>
        <Body1P $color="icon-info">
          Note: this can be done later in SCM connection settings
        </Body1P>
        <FormField
          required
          label="Owner"
          hint="should be a GitHub organization or repo slug"
        >
          <Input
            placeholder="Enter webhook owner"
            value={owner}
            onChange={(e) => setOwner(e.target.value)}
          />
        </FormField>
        <Flex
          width="100%"
          justify="space-between"
        >
          <Button
            tertiary
            type="button"
            padding="none"
            css={{ color: colors['text-xlight'] }}
            onClick={() => setWebhookPending(false)}
          >
            {"Skip (I'll do it later)"}
          </Button>
          <Button
            type="submit"
            disabled={!owner}
            loading={webhookLoading}
          >
            Create webhook
          </Button>
        </Flex>
      </WebhookFormSC>
    )

  return <ManualSetup onCreated={() => setWebhookPending(true)} />
}

const WebhookFormSC = styled.form(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  wordBreak: 'break-word',
}))
