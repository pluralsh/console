import {
  Card,
  ClipboardChecked,
  CloseIcon,
  Flex,
  IconFrame,
} from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert.tsx'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders.tsx'
import {
  AwaitingReviewAgentRunFragment,
  AwaitingReviewDevboxInstanceFragment,
  AwaitingReviewStackFragment,
  AwaitingReviewWorkbenchActivityFragment,
} from 'generated/graphql'
import { ApolloError } from '@apollo/client'
import isEmpty from 'lodash/isEmpty'
import { ComponentProps } from 'react'
import { useTheme } from 'styled-components'
import { AwaitingReviewAgentRunItem } from './AwaitingReviewAgentRunItem'
import { AwaitingReviewDevboxItem } from './AwaitingReviewDevboxItem'
import { AwaitingReviewItem } from './AwaitingReviewItem'
import { AwaitingReviewWorkbenchActivityItem } from './AwaitingReviewWorkbenchActivityItem'
import { Overline } from 'components/cd/utils/PermissionsModal'

export function AwaitingReviewPanel({
  stacks,
  agentRuns,
  activities,
  devboxes,
  loading,
  error,
  onClose,
  ...props
}: ComponentProps<typeof Card> & {
  stacks: AwaitingReviewStackFragment[]
  agentRuns: AwaitingReviewAgentRunFragment[]
  activities: AwaitingReviewWorkbenchActivityFragment[]
  devboxes: AwaitingReviewDevboxInstanceFragment[]
  loading: boolean
  error?: ApolloError
  onClose: () => void
}) {
  const theme = useTheme()
  const hasItems =
    !isEmpty(stacks) ||
    !isEmpty(agentRuns) ||
    !isEmpty(activities) ||
    !isEmpty(devboxes)

  return (
    <Card
      fillLevel={1}
      css={{
        display: 'flex',
        flexDirection: 'column',
        border: theme.borders['fill-two'],
        minHeight: 0,
        width: 460,
        maxHeight: '70vh',
      }}
      {...props}
    >
      <Flex
        align="center"
        gap="xsmall"
        padding="small"
        css={{ borderBottom: theme.borders['fill-two'] }}
      >
        <IconFrame icon={<ClipboardChecked color="icon-xlight" />} />
        <Overline css={{ flexGrow: 1 }}>Awaiting review</Overline>
        <IconFrame
          clickable
          size="medium"
          icon={<CloseIcon color="icon-light" />}
          onClick={onClose}
          tooltip="Close"
        />
      </Flex>
      <div
        css={{
          overflow: 'auto',
          minHeight: 0,
          '& > *:not(:last-child)': {
            borderBottom: theme.borders['fill-two'],
          },
        }}
      >
        {loading && !hasItems ? (
          <RectangleSkeleton
            $width="100%"
            $height={120}
            css={{ padding: theme.spacing.medium }}
          />
        ) : error ? (
          <GqlError
            error={error}
            margin="medium"
          />
        ) : !hasItems ? (
          <div
            css={{
              color: theme.colors['text-light'],
              minHeight: 120,
              padding: theme.spacing.medium,
            }}
          >
            Nothing is awaiting review.
          </div>
        ) : (
          <>
            {devboxes.map((instance) => (
              <AwaitingReviewDevboxItem
                key={instance.id}
                instance={instance}
                onNavigate={onClose}
              />
            ))}
            {activities.map((activity) => (
              <AwaitingReviewWorkbenchActivityItem
                key={activity.id}
                activity={activity}
                onNavigate={onClose}
              />
            ))}
            {agentRuns.map((agentRun) => (
              <AwaitingReviewAgentRunItem
                key={agentRun.id}
                agentRun={agentRun}
                onNavigate={onClose}
              />
            ))}
            {stacks.map((stack) => (
              <AwaitingReviewItem
                key={stack.id}
                stack={stack}
                onNavigate={onClose}
              />
            ))}
          </>
        )}
      </div>
    </Card>
  )
}
