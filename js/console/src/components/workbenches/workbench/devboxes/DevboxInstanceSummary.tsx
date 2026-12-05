import {
  Button,
  CloseIcon,
  ICON_FRAME_ICON_SIZE,
  IconFrame,
  ReloadIcon,
} from '@pluralsh/design-system'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import {
  DevboxInstanceTinyFragment,
  useSummarizeDevboxInstanceMutation,
} from 'generated/graphql'
import styled from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'

// a summary older than the instance's latest activity no longer covers it
export const summaryOutdated = (
  instance: Pick<DevboxInstanceTinyFragment, 'summarizedAt' | 'lastActivityAt'>
) =>
  !!instance.summarizedAt &&
  !!instance.lastActivityAt &&
  new Date(instance.lastActivityAt) > new Date(instance.summarizedAt)

// the shelf under the instance header: what the box has been doing, written by
// AI from its sessions' titles and pull requests
export function DevboxInstanceSummary({
  instance,
  onClose,
}: {
  instance: DevboxInstanceTinyFragment
  onClose: () => void
}) {
  const { popToast } = useSimpleToast()
  const [summarize, { loading }] = useSummarizeDevboxInstanceMutation({
    variables: { id: instance.id },
    onError: (e) => popToast({ content: e.message, severity: 'danger' }),
  })
  const outdated = summaryOutdated(instance)

  return (
    <ShelfSC aria-label="Instance summary">
      <BodySC>
        {instance.summary ? (
          <TextSC>{instance.summary}</TextSC>
        ) : (
          <EmptySC>
            No summary yet. One is written once this instance's sessions have
            done some work, or you can write one now.
          </EmptySC>
        )}
        {instance.summarizedAt && (
          <MetaSC title={formatDateTime(instance.summarizedAt)}>
            Summarized {fromNow(instance.summarizedAt)}
            {outdated && ' · there has been activity since'}
          </MetaSC>
        )}
      </BodySC>
      <ActionsSC>
        <Button
          small
          tertiary
          loading={loading}
          startIcon={<ReloadIcon size={ICON_FRAME_ICON_SIZE.small} />}
          onClick={() => summarize()}
        >
          {instance.summary ? 'Refresh' : 'Summarize'}
        </Button>
        <IconFrame
          clickable
          size="small"
          aria-label="Close summary"
          tooltip="Close summary"
          icon={<CloseIcon />}
          onClick={onClose}
        />
      </ActionsSC>
    </ShelfSC>
  )
}

const ShelfSC = styled.section(({ theme }) => ({
  display: 'flex',
  alignItems: 'flex-start',
  gap: theme.spacing.medium,
  flexShrink: 0,
  maxHeight: 200,
  padding: `${theme.spacing.small} ${theme.spacing.large}`,
  backgroundColor: theme.colors['fill-zero'],
  borderBottom: theme.borders.hairline,
}))

const BodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  flex: 1,
  minWidth: 0,
  maxHeight: '100%',
  overflowY: 'auto',
}))

const TextSC = styled.p(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-light'],
  margin: 0,
  whiteSpace: 'pre-wrap',
}))

const EmptySC = styled.p(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
  margin: 0,
}))

const MetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
}))

const ActionsSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flexShrink: 0,
}))
