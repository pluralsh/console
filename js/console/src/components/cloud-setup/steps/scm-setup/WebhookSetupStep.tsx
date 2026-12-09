import { Button, Flex, FormField, Input } from '@pluralsh/design-system'
import { useUpdateState } from 'components/hooks/useUpdateState'
import {
  ScmWebhookPointerDetails,
  ScmWebhookPointerFields,
} from 'components/self-service/pr/scm/CreateScmWebhook'
import { GqlError } from 'components/utils/Alert'
import { Body1P } from 'components/utils/typography/Text'
import {
  ScmType,
  ScmWebhookAttributes,
  useCreateScmWebhookMutation,
  useCreateScmWebhookPointerMutation,
  useScmConnectionSuspenseQuery,
} from 'generated/graphql'
import { ApolloError } from '@apollo/client'
import { ReactNode, useState } from 'react'
import styled, { useTheme } from 'styled-components'
import { generateRandomAlphanumeric } from 'utils/generateRandomAlphanumeric'

import { PLURAL_SCM_CONNECTION } from './ManualGitSetup'

// Onboarding's webhook step, so Plural hears about pushes and pull requests. It first has Plural create an
// organization webhook with the plural connection's token. That needs organization webhook access the token may
// not have (and a personal account has no organization), so if it fails, it falls back to a webhook the user adds
// in GitHub by hand, which Plural just points at.
export function WebhookSetupStep({
  onDone,
  onConnectScm,
}: {
  onDone: () => void
  onConnectScm: () => void
}) {
  const { data } = useScmConnectionSuspenseQuery({
    variables: { name: PLURAL_SCM_CONNECTION },
    fetchPolicy: 'cache-and-network',
  })
  const connection = data.scmConnection
  const [manual, setManual] = useState(false)
  // why creating it with the connection failed, shown above the manual form
  const [autoError, setAutoError] = useState<ApolloError | undefined>()
  const [owner, setOwner] = useState('')

  if (!connection)
    return (
      <Flex
        direction="column"
        gap="medium"
        align="flex-start"
      >
        <Body1P>
          Connect source control first. The webhook is created with that
          connection.
        </Body1P>
        <Button
          secondary
          onClick={onConnectScm}
        >
          Connect source control
        </Button>
      </Flex>
    )

  if (manual)
    return (
      <ManualWebhook
        owner={owner}
        autoError={autoError}
        onDone={onDone}
        onBack={() => {
          setAutoError(undefined)
          setManual(false)
        }}
      />
    )

  return (
    <AutomaticWebhook
      connectionId={connection.id}
      owner={owner}
      setOwner={setOwner}
      onDone={onDone}
      onManual={(error) => {
        setAutoError(error)
        setManual(true)
      }}
    />
  )
}

function AutomaticWebhook({
  connectionId,
  owner,
  setOwner,
  onDone,
  onManual,
}: {
  connectionId: string
  owner: string
  setOwner: (owner: string) => void
  onDone: () => void
  onManual: (error?: ApolloError) => void
}) {
  const [createWebhook, { loading }] = useCreateScmWebhookMutation({
    variables: { connectionId, owner: owner.trim() },
    onCompleted: onDone,
    onError: onManual,
  })

  return (
    <FormSC
      onSubmit={(e) => {
        e.preventDefault()
        if (owner.trim()) createWebhook()
      }}
    >
      <Body1P>
        Enter your GitHub organization and Plural will create a webhook there
        with your connection's token. This needs a token that can manage
        organization webhooks: a classic token with the admin:org_hook scope, or
        a fine-grained token with the organization Webhooks permission.
      </Body1P>
      <FormField
        required
        label="GitHub organization"
      >
        <Input
          placeholder="Enter organization"
          value={owner}
          onChange={(e) => setOwner(e.target.value)}
        />
      </FormField>
      <StepActions onSkip={onDone}>
        <Flex gap="small">
          <Button
            secondary
            type="button"
            onClick={() => onManual()}
          >
            Add it in GitHub myself
          </Button>
          <Button
            type="submit"
            disabled={!owner.trim()}
            loading={loading}
          >
            Create webhook
          </Button>
        </Flex>
      </StepActions>
    </FormSC>
  )
}

function ManualWebhook({
  owner,
  autoError,
  onDone,
  onBack,
}: {
  owner: string
  autoError?: ApolloError
  onDone: () => void
  onBack: () => void
}) {
  const { state: formState, update: updateFormState } = useUpdateState<
    Partial<ScmWebhookAttributes>
  >({
    type: ScmType.Github,
    owner: owner.trim(),
    hmac: generateRandomAlphanumeric(32),
  })
  const [createPointer, { data, loading, error }] =
    useCreateScmWebhookPointerMutation()
  const hook = data?.createScmWebhookPointer
  const { hmac, owner: hookOwner } = formState
  const allowSubmit = !!hmac?.trim() && !!hookOwner?.trim()

  if (hook)
    return (
      <Flex
        direction="column"
        gap="medium"
      >
        <Body1P>
          In GitHub, open Settings, then Webhooks, on your organization or
          repository, and add a webhook with this payload URL and secret. Set
          the content type to application/json and send every event.
        </Body1P>
        <ScmWebhookPointerDetails
          url={hook.url}
          hmac={hmac?.trim()}
        />
        <Flex justify="flex-end">
          <Button onClick={onDone}>I've added the webhook</Button>
        </Flex>
      </Flex>
    )

  return (
    <FormSC
      onSubmit={(e) => {
        e.preventDefault()
        if (hookOwner && hmac && allowSubmit)
          createPointer({
            variables: {
              attributes: {
                type: ScmType.Github,
                owner: hookOwner.trim(),
                hmac: hmac.trim(),
              },
            },
          })
      }}
    >
      {(error ?? autoError) && (
        <GqlError
          header={
            error
              ? 'Something went wrong'
              : "Plural couldn't create the webhook with your connection's token"
          }
          error={error ?? autoError}
        />
      )}
      <Body1P>
        Add the webhook in GitHub yourself. Enter the organization or repository
        it goes on, and Plural will give you the URL and secret to use.
      </Body1P>
      <ScmWebhookPointerFields
        fixedType
        formState={formState}
        updateFormState={updateFormState}
      />
      <StepActions onSkip={onDone}>
        <Flex gap="small">
          <Button
            secondary
            type="button"
            onClick={onBack}
          >
            Back
          </Button>
          <Button
            type="submit"
            disabled={!allowSubmit}
            loading={loading}
          >
            Continue
          </Button>
        </Flex>
      </StepActions>
    </FormSC>
  )
}

function StepActions({
  onSkip,
  children,
}: {
  onSkip: () => void
  children: ReactNode
}) {
  const { colors } = useTheme()

  return (
    <Flex
      width="100%"
      justify="space-between"
    >
      <Button
        tertiary
        type="button"
        padding="none"
        css={{ color: colors['text-xlight'] }}
        onClick={onSkip}
      >
        {"Skip (I'll do it later)"}
      </Button>
      {children}
    </Flex>
  )
}

const FormSC = styled.form(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  wordBreak: 'break-word',
}))
