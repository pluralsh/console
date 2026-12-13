import { Button, Card, Flex, Switch } from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { useDeploymentSettings } from 'components/contexts/DeploymentSettingsContext'
import { GqlError } from 'components/utils/Alert'
import { Confirm } from 'components/utils/Confirm'
import { ScrollablePage } from 'components/utils/layout/ScrollablePage'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { StretchedFlex } from 'components/utils/StretchedFlex'
import { StackedText } from 'components/utils/table/StackedText'
import {
  useRemoveRootCredentialsMutation,
  useUpdateDeploymentSettingsMutation,
  useWipeAccessTokensMutation,
} from 'generated/graphql'
import { ReactNode, useState } from 'react'
import { useTheme } from 'styled-components'

export function SecuritySettings() {
  const { spacing } = useTheme()
  const { me } = useLogin()
  const isAdmin = !!me?.roles?.admin

  return (
    <ScrollablePage contentStyles={{ paddingTop: 0 }}>
      <Flex
        direction="column"
        gap="medium"
      >
        <SecurityToggle
          field="prohibitStaticTokens"
          title="Prohibit static tokens"
          description="Refuse requests to create access tokens, leaving federated credentials and service account identities as the way in. Existing tokens keep working until they're deleted."
          disabled={!isAdmin}
        />
        <SecurityToggle
          field="prohibitUnscopedTokens"
          title="Prohibit unscoped tokens"
          description="Refuse requests to create access tokens without scopes, so every new token is limited to the apis it names. Existing tokens keep working until they're deleted."
          disabled={!isAdmin}
        />
        <Card css={{ padding: spacing.large }}>
          <Flex
            direction="column"
            gap="large"
          >
            <RemoveRootCredentials disabled={!isAdmin} />
            <WipeAccessTokens disabled={!isAdmin} />
          </Flex>
        </Card>
        {!isAdmin && (
          <StackedText
            first="Only admins can change these settings"
            firstPartialType="body2"
            firstColor="text-light"
          />
        )}
      </Flex>
    </ScrollablePage>
  )
}

type SecurityToggleField = 'prohibitStaticTokens' | 'prohibitUnscopedTokens'

function SecurityToggle({
  field,
  title,
  description,
  disabled,
}: {
  field: SecurityToggleField
  title: string
  description: string
  disabled: boolean
}) {
  const { spacing } = useTheme()
  const { popToast } = useSimpleToast()
  const { security } = useDeploymentSettings()
  const enabled = !!security?.[field]

  const [mutation, { loading, error }] = useUpdateDeploymentSettingsMutation({
    onCompleted: () =>
      popToast({ content: 'Security settings updated', severity: 'success' }),
    refetchQueries: ['DeploymentSettings'],
    awaitRefetchQueries: true,
  })

  return (
    <Card css={{ padding: spacing.large }}>
      {error && <GqlError error={error} />}
      <StretchedFlex>
        <StackedText
          first={title}
          firstPartialType="body2Bold"
          firstColor="text"
          second={description}
        />
        <Switch
          checked={enabled}
          disabled={disabled || loading}
          onChange={(checked) =>
            mutation({
              variables: { attributes: { security: { [field]: checked } } },
            })
          }
        />
      </StretchedFlex>
    </Card>
  )
}

// the actions share one width, so their buttons line up instead of stepping with their labels
const ACTION_BUTTON_WIDTH = 150

function useDeletedToast() {
  const { popToast } = useSimpleToast()
  return (deleted: Nullable<number>) =>
    popToast({
      content: `Deleted ${deleted ?? 0} access tokens`,
      severity: 'success',
    })
}

function RemoveRootCredentials({ disabled }: { disabled: boolean }) {
  const toast = useDeletedToast()
  const [mutation, { loading, error }] = useRemoveRootCredentialsMutation()

  return (
    <DestructiveAction
      disabled={disabled}
      title="Remove root user credentials"
      description="Deletes every access token of the user the management cluster's console controller acts as (console@plural.sh unless the controller is configured otherwise). Do this once the controller authenticates with its federated service account token."
      label="Remove credentials"
      confirmText="This deletes every access token of the console controller's user. Anything still using one, like a console controller that hasn't federated, loses access."
      loading={loading}
      error={error}
      run={async () =>
        toast((await mutation()).data?.removeRootCredentials?.deleted)
      }
    />
  )
}

function WipeAccessTokens({ disabled }: { disabled: boolean }) {
  const toast = useDeletedToast()
  const [mutation, { loading, error }] = useWipeAccessTokensMutation()

  return (
    <DestructiveAction
      disabled={disabled}
      title="Wipe all access tokens"
      description="Deletes every access token in the console, for every user and service account."
      label="Wipe tokens"
      confirmText="This deletes every access token in the console. Every script, integration and controller using one loses access, and new tokens have to be created and distributed."
      loading={loading}
      error={error}
      run={async () =>
        toast((await mutation()).data?.wipeAccessTokens?.deleted)
      }
      confirmationEnabled
    />
  )
}

function DestructiveAction({
  disabled,
  title,
  description,
  label,
  confirmText,
  loading,
  error,
  run,
  confirmationEnabled = false,
}: {
  disabled: boolean
  title: string
  description: string
  label: string
  confirmText: ReactNode
  loading: boolean
  error?: any
  run: () => Promise<unknown>
  confirmationEnabled?: boolean
}) {
  const [open, setOpen] = useState(false)

  return (
    <StretchedFlex>
      <StackedText
        first={title}
        firstPartialType="body2Bold"
        firstColor="text"
        second={description}
      />
      <Button
        small
        destructive
        disabled={disabled}
        onClick={() => setOpen(true)}
        style={{ width: ACTION_BUTTON_WIDTH, flexShrink: 0 }}
      >
        {label}
      </Button>
      <Confirm
        open={open}
        close={() => setOpen(false)}
        title={title}
        text={confirmText}
        label={label}
        destructive
        loading={loading}
        error={error}
        submit={() =>
          run()
            .then(() => setOpen(false))
            .catch(() => {})
        }
        confirmationEnabled={confirmationEnabled}
        confirmationText="wipe"
      />
    </StretchedFlex>
  )
}
