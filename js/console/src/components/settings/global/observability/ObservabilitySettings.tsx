import { Button, Card, FormField, Input } from '@pluralsh/design-system'

import { FormEventHandler, useCallback } from 'react'
import styled, { useTheme } from 'styled-components'

import { useUpdateState } from 'components/hooks/useUpdateState'
import { GqlError } from 'components/utils/Alert'
import {
  DeploymentSettingsFragment,
  LogDriver,
  useUpdateDeploymentSettingsMutation,
} from 'generated/graphql'

import { useGlobalSettingsContext } from '../GlobalSettings'

function filterIncomplete(attrs) {
  ;['lokiConnection', 'prometheusConnection'].forEach((k) => {
    if (!attrs[k]?.password) {
      delete attrs[k]
    }
  })

  return attrs
}

export default function ObservabilitySettings() {
  const theme = useTheme()
  const { deploymentSettings, refetch } = useGlobalSettingsContext()
  const formState = useUpdateState({
    prometheusConnection: prune(deploymentSettings.prometheusConnection),
    lokiConnection: prune(deploymentSettings.lokiConnection),
  })

  const [updateSettings, { loading, error }] =
    useUpdateDeploymentSettingsMutation()

  const allowSubmit = formState.hasUpdates
  const logStore = logStoreOf(deploymentSettings.logging)

  const onSubmit = useCallback<FormEventHandler>(
    (e) => {
      e.preventDefault()
      const attributes = {
        prometheusConnection: formState.state.prometheusConnection.host
          ? formState.state.prometheusConnection
          : undefined,
        lokiConnection: formState.state.lokiConnection.host
          ? formState.state.lokiConnection
          : undefined,
      }

      if (allowSubmit) {
        updateSettings({
          variables: {
            attributes: filterIncomplete(attributes),
          },
          onCompleted: (data) => {
            const { lokiConnection, prometheusConnection } =
              data?.updateDeploymentSettings || {}

            formState.update({
              ...(lokiConnection
                ? { lokiConnection: prune(lokiConnection) }
                : {}),
              ...(prometheusConnection
                ? { prometheusConnection: prune(prometheusConnection) }
                : {}),
            })
            refetch()
          },
        })
      }
    },
    [allowSubmit, formState, refetch, updateSettings]
  )

  return (
    <ObservabilitySettingsCardSC>
      <form
        css={{
          display: 'flex',
          flexDirection: 'column',
          gap: theme.spacing.medium,
        }}
        onSubmit={onSubmit}
      >
        {error && (
          <GqlError
            error={error}
            header="Failed to update observability settings"
          />
        )}
        <SubmitRow
          loading={loading}
          allowSubmit={allowSubmit}
          formState={formState}
        />
        <HttpForm
          name="Prometheus connection"
          connection={formState.state.prometheusConnection}
          setConnection={(prometheusConnection) =>
            formState.update({ prometheusConnection })
          }
        />
        {logStore ? (
          <LogStoreConnection store={logStore} />
        ) : (
          <HttpForm
            name="Loki connection"
            connection={formState.state.lokiConnection}
            setConnection={(lokiConnection) =>
              formState.update({ lokiConnection })
            }
          />
        )}
      </form>
    </ObservabilitySettingsCardSC>
  )
}

const ObservabilitySettingsCardSC = styled(Card)(({ theme }) => ({
  padding: theme.spacing.xlarge,
}))

function HttpForm({ name, connection, setConnection }) {
  return (
    <FormWrapperSC>
      <StepHeaderSC>{name}</StepHeaderSC>
      <FormRowSC>
        <FormField label="Host">
          <Input
            value={connection?.host || ''}
            placeholder="https://some.domain"
            onChange={(e) =>
              setConnection({ ...connection, host: e.currentTarget.value })
            }
          />
        </FormField>
        <FormField label="User">
          <Input
            value={connection?.user || ''}
            placeholder="plural-user"
            onChange={(e) =>
              setConnection({ ...connection, user: e.currentTarget.value })
            }
          />
        </FormField>
      </FormRowSC>
      <FormField label="Password">
        <Input
          inputProps={{ type: 'password' }}
          value={connection?.password || ''}
          placeholder="super secret password"
          onChange={(e) =>
            setConnection({ ...connection, password: e.currentTarget.value })
          }
        />
      </FormField>
    </FormWrapperSC>
  )
}

const StepHeaderSC = styled.h2(({ theme }) => ({
  ...theme.partials.text.subtitle2,
}))
const FormWrapperSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  marginBottom: theme.spacing.large,
}))
const FormRowSC = styled.div(({ theme }) => ({
  display: 'flex',
  gap: theme.spacing.large,
  '& > *': {
    flex: 1,
  },
}))

// an unset host stays empty, so the input shows its placeholder rather than a made-up URL
function prune(connection) {
  return {
    host: connection?.host || '',
    user: connection?.user,
    password: connection?.password,
  }
}

const LOG_DRIVER_NAMES: Record<LogDriver, string> = {
  [LogDriver.Loki]: 'Loki',
  [LogDriver.Elastic]: 'Elasticsearch',
  [LogDriver.Opensearch]: 'OpenSearch',
  [LogDriver.Victoria]: 'VictoriaLogs',
}

type LogStore = {
  provider: string
  host?: Nullable<string>
  details: { label: string; value: string }[]
}

// The connection console reads logs through: the one of the configured log driver, which the legacy top-level loki
// connection doesn't reflect. Nothing when log aggregation isn't set up.
function logStoreOf(
  logging: Nullable<DeploymentSettingsFragment['logging']>
): Nullable<LogStore> {
  const driver = logging?.driver
  if (!logging?.enabled || !driver) return null
  const conn =
    driver === LogDriver.Loki
      ? logging.loki
      : driver === LogDriver.Elastic
        ? logging.elastic
        : driver === LogDriver.Opensearch
          ? logging.opensearch
          : logging.victoria
  const details = [
    { label: 'User', value: conn && 'user' in conn ? conn.user : null },
    { label: 'Index', value: conn && 'index' in conn ? conn.index : null },
    {
      label: 'AWS region',
      value: conn && 'awsRegion' in conn ? conn.awsRegion : null,
    },
  ].filter((d): d is { label: string; value: string } => !!d.value)

  return { provider: LOG_DRIVER_NAMES[driver], host: conn?.host, details }
}

function LogStoreConnection({ store }: { store: LogStore }) {
  return (
    <FormWrapperSC>
      <StepHeaderSC>{store.provider} connection</StepHeaderSC>
      <FormRowSC>
        <FormField label="URL">
          <Input
            disabled
            value={store.host || ''}
            placeholder={`No ${store.provider} URL configured`}
          />
        </FormField>
        {store.details.map(({ label, value }) => (
          <FormField
            key={label}
            label={label}
          >
            <Input
              disabled
              value={value}
            />
          </FormField>
        ))}
      </FormRowSC>
    </FormWrapperSC>
  )
}

function SubmitRow({ allowSubmit, loading, formState }) {
  const theme = useTheme()

  return (
    <div
      css={{
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
      }}
    >
      <span
        css={{
          ...theme.partials.text.overline,
          color: theme.colors['text-xlight'],
        }}
      >
        observability settings
      </span>
      <div
        css={{
          display: 'flex',
          gap: theme.spacing.medium,
        }}
      >
        <Button
          secondary
          type="button"
          onClick={() => formState.reset()}
        >
          Cancel
        </Button>
        <Button
          primary
          type="submit"
          disabled={!allowSubmit}
          loading={loading}
        >
          Save
        </Button>
      </div>
    </div>
  )
}
