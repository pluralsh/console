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
        <ProhibitStaticTokens disabled={!isAdmin} />
        <Card css={{ padding: spacing.large }}>
          <Flex
            direction="column"
            gap="large"
          >
            <DestructiveAction
              disabled={!isAdmin}
              title="Remove root user credentials"
              description="Deletes every access token of console@plural.sh, the user the management cluster's console controller acts as. Do this once the controller authenticates with its federated service account token."
              label="Remove credentials"
              confirmText="This deletes every access token of the root user. Anything still using one, like a console controller that hasn't federated, loses access."
              useMutation={useRemoveRootCredentialsMutation}
              deleted={(data) => data?.removeRootCredentials?.deleted}
            />
            <DestructiveAction
              disabled={!isAdmin}
              title="Wipe all access tokens"
              description="Deletes every access token in the console, for every user and service account."
              label="Wipe tokens"
              confirmText="This deletes every access token in the console. Every script, integration and controller using one loses access, and new tokens have to be created and distributed."
              useMutation={useWipeAccessTokensMutation}
              deleted={(data) => data?.wipeAccessTokens?.deleted}
              confirmationEnabled
            />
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

function ProhibitStaticTokens({ disabled }: { disabled: boolean }) {
  const { spacing } = useTheme()
  const { popToast } = useSimpleToast()
  const { security } = useDeploymentSettings()
  const prohibited = !!security?.prohibitStaticTokens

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
          first="Prohibit static tokens"
          firstPartialType="body2Bold"
          firstColor="text"
          second="Refuse requests to create access tokens, leaving federated credentials and service account identities as the way in. Existing tokens keep working until they're deleted."
        />
        <Switch
          checked={prohibited}
          disabled={disabled || loading}
          onChange={(checked) =>
            mutation({
              variables: {
                attributes: { security: { prohibitStaticTokens: checked } },
              },
            })
          }
        />
      </StretchedFlex>
    </Card>
  )
}

type DeletedData<T> = (data: Nullable<T>) => Nullable<number>

function DestructiveAction<T>({
  disabled,
  title,
  description,
  label,
  confirmText,
  useMutation,
  deleted,
  confirmationEnabled = false,
}: {
  disabled: boolean
  title: string
  description: string
  label: string
  confirmText: ReactNode
  useMutation: (options: {
    onCompleted: (data: T) => void
  }) => readonly [() => Promise<unknown>, { loading: boolean; error?: any }]
  deleted: DeletedData<T>
  confirmationEnabled?: boolean
}) {
  const { popToast } = useSimpleToast()
  const [open, setOpen] = useState(false)
  const [mutation, { loading, error }] = useMutation({
    onCompleted: (data) => {
      setOpen(false)
      popToast({
        content: `Deleted ${deleted(data) ?? 0} access tokens`,
        severity: 'success',
      })
    },
  })

  return (
    <StretchedFlex>
      <StackedText
        first={title}
        firstPartialType="body2Bold"
        firstColor="text"
        second={description}
      />
      <Button
        destructive
        disabled={disabled}
        onClick={() => setOpen(true)}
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
        submit={() => mutation()}
        confirmationEnabled={confirmationEnabled}
        confirmationText="wipe"
      />
    </StretchedFlex>
  )
}
