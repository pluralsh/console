import { Button, Card, GearTrainIcon } from '@pluralsh/design-system'
import { ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { CSSProperties, StyledObject, useTheme } from 'styled-components'
import { AI_SETTINGS_AI_PROVIDER_ABS_PATH } from '../../routes/settingsRoutesConst.tsx'
import { Body1BoldP } from '../utils/typography/Text.tsx'

export function EmptyStateCompact({
  message,
  description,
  icon,
  children,
  cssProps,
}: {
  message: string
  description: string
  icon?: ReactNode
  children?: ReactNode
  cssProps?: StyledObject
}) {
  const theme = useTheme()

  return (
    <Card
      css={{
        alignItems: 'center',
        display: 'flex',
        flexDirection: 'column',
        gap: theme.spacing.xxsmall,
        height: '100%',
        justifyContent: 'center',
        padding: theme.spacing.xlarge,
        ...cssProps,
      }}
    >
      {icon && <div css={{ margin: theme.spacing.medium }}>{icon}</div>}
      <Body1BoldP>{message}</Body1BoldP>
      <p
        css={{
          color: theme.colors['text-xlight'],
          maxWidth: 480,
          textAlign: 'center',
        }}
      >
        {description}
      </p>
      <div css={{ margin: theme.spacing.medium }}>{children}</div>
    </Card>
  )
}

export function AIDisabledState({
  cssProps,
  showCta = true,
}: {
  cssProps?: CSSProperties
  showCta?: boolean
}) {
  return (
    <EmptyStateCompact
      cssProps={{ justifyContent: 'start', ...cssProps }}
      icon={
        <img
          src="/ai.png"
          alt="Plural AI features are disabled"
          width={480}
        />
      }
      message="Plural AI features are disabled"
      description="Leverage Plural's unique real-time telemetry to automate diagnostics, receive precise fix recommendations, and keep your team informed with instant insights across all clusters."
    >
      {showCta && (
        <Button
          as={Link}
          startIcon={<GearTrainIcon />}
          to={AI_SETTINGS_AI_PROVIDER_ABS_PATH}
        >
          Go to settings
        </Button>
      )}
    </EmptyStateCompact>
  )
}
