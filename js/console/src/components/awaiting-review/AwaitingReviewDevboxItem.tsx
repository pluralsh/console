import { Button, Chip, IconFrame, Flex } from '@pluralsh/design-system'
import { DevboxInstanceStatusIcon } from 'components/workbenches/workbench/devboxes/DevboxInstanceStatusIcon'
import { StretchedFlex } from 'components/utils/StretchedFlex.tsx'
import { StackedText } from 'components/utils/table/StackedText'
import {
  AwaitingReviewDevboxInstanceFragment,
  DevboxInstanceStatus,
} from 'generated/graphql'
import { Link } from 'react-router-dom'
import { getWorkbenchDevboxInstanceAbsPath } from 'routes/workbenchesRoutesConsts'
import { useTheme } from 'styled-components'

// one of your devbox instances with a thread waiting on you: a permission
// request, a question or a workbench MCP approval
export function AwaitingReviewDevboxItem({
  instance,
  onNavigate,
}: {
  instance: AwaitingReviewDevboxInstanceFragment
  onNavigate: () => void
}) {
  const theme = useTheme()
  const name = instance.name || instance.id.slice(0, 8)

  return (
    <div
      css={{
        display: 'flex',
        flexDirection: 'column',
        gap: theme.spacing.medium,
        padding: theme.spacing.large,
      }}
    >
      <Flex
        align="center"
        gap="medium"
      >
        <IconFrame
          circle
          size="large"
          type="secondary"
          icon={
            <DevboxInstanceStatusIcon
              instance={{
                status: DevboxInstanceStatus.Running,
                statusReason: null,
                foregroundState: null,
                needsReview: true,
              }}
            />
          }
          css={{
            flexShrink: 0,
            border: theme.borders['fill-two'],
            backgroundColor: 'transparent',
          }}
        />
        <StackedText
          first={name}
          firstPartialType="body2Bold"
          firstColor="text"
          second={instance.shortSummary || 'A devbox thread is waiting on you'}
          truncate
          css={{ flex: 1, minWidth: 0 }}
        />
        {instance.workbench?.name && (
          <Chip
            size="small"
            css={{ flexShrink: 0 }}
          >
            {instance.workbench.name}
          </Chip>
        )}
      </Flex>
      <StretchedFlex
        align="center"
        gap="small"
      >
        <Chip
          size="small"
          severity="warning"
        >
          Needs your review
        </Chip>
        <Button
          small
          as={Link}
          to={getWorkbenchDevboxInstanceAbsPath({
            workbenchId: instance.workbench?.id,
            instanceId: instance.id,
          })}
          onClick={onNavigate}
        >
          Open devbox
        </Button>
      </StretchedFlex>
    </div>
  )
}
