import {
  Button,
  CloseIcon,
  GearTrainIcon,
  ICON_FRAME_ICON_SIZE,
  IconFrame,
  ReloadIcon,
  WarningIcon,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import {
  DevboxAgentType,
  DevboxFragment,
  DevboxInstanceFragment,
  DevboxInstanceTinyFragment,
  useSummarizeDevboxInstanceMutation,
} from 'generated/graphql'
import { Link } from 'react-router-dom'
import { getAiSettingsDevboxAbsPath } from 'routes/settingsRoutesConst'
import styled from 'styled-components'
import { formatDateTime, fromNow } from 'utils/datetime'
import { shortDigest } from './DevboxChips'
import { devboxProblems } from './devboxConditions'
import {
  DetailLabelSC,
  DevboxInstanceFacts,
  FactGroupSC,
  FactsSC,
} from './DevboxInstanceFacts'

// a summary older than the instance's latest activity no longer covers it
export const summaryOutdated = (
  instance: Pick<DevboxInstanceTinyFragment, 'summarizedAt' | 'lastActivityAt'>
) =>
  !!instance.summarizedAt &&
  !!instance.lastActivityAt &&
  new Date(instance.lastActivityAt) > new Date(instance.summarizedAt)

// the shelf under the instance header: where the instance runs, what it has been
// doing (written by AI from its sessions' titles and pull requests), then its box
export function DevboxInstanceSummary({
  instance,
  agent,
  now,
  onClose,
}: {
  instance: DevboxInstanceFragment
  agent?: Nullable<DevboxAgentType>
  now: Date
  onClose: () => void
}) {
  const { popToast } = useSimpleToast()
  const [summarize, { loading }] = useSummarizeDevboxInstanceMutation({
    variables: { id: instance.id },
    onError: (e) => popToast({ content: e.message, severity: 'danger' }),
  })
  const outdated = summaryOutdated(instance)

  return (
    <ShelfSC aria-label="About this instance">
      <BodySC>
        <TopSC>
          <DevboxInstanceFacts
            instance={instance}
            agent={agent}
            now={now}
          />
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
        </TopSC>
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
      {instance.devbox && <BoxDetails box={instance.devbox} />}
    </ShelfSC>
  )
}

// the box's settings page is an admin's, so what others need of it is here
function BoxDetails({ box }: { box: DevboxFragment }) {
  const { me } = useLogin()
  const digest = shortDigest(box.resolvedImage)
  const facts = [
    { label: 'Devbox', value: box.name },
    { label: 'Image', value: box.image },
    { label: 'Digest', value: digest, title: box.resolvedImage },
    {
      label: 'Last heartbeat',
      value: box.lastHeartbeatAt ? fromNow(box.lastHeartbeatAt) : 'never',
    },
  ].filter(({ value }) => !!value)

  return (
    <BoxSC>
      <BoxFactsSC>
        <FactsSC>
          {facts.map(({ label, value, title }) => (
            <FactGroupSC key={label}>
              <DetailLabelSC>{label}</DetailLabelSC>
              <ValueSC title={title ?? undefined}>{value}</ValueSC>
            </FactGroupSC>
          ))}
        </FactsSC>
        {devboxProblems(box).map(({ type, title, message }) => (
          <ProblemSC key={type}>
            <WarningIcon
              size={12}
              color="icon-warning"
            />
            <span>
              <strong>{title}</strong>
              {message && ` · ${message}`}
            </span>
          </ProblemSC>
        ))}
      </BoxFactsSC>
      {me?.roles?.admin && (
        <Button
          small
          tertiary
          as={Link}
          to={getAiSettingsDevboxAbsPath(box.id)}
          startIcon={<GearTrainIcon size={ICON_FRAME_ICON_SIZE.small} />}
        >
          Open in settings
        </Button>
      )}
    </BoxSC>
  )
}

const ShelfSC = styled.section(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  flexShrink: 0,
  maxHeight: '40vh',
  overflowY: 'auto',
  padding: `${theme.spacing.small} ${theme.spacing.large}`,
  backgroundColor: theme.colors['fill-zero'],
  borderBottom: theme.borders.hairline,
}))

const BodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
}))

// the buttons stay in the corner, so the summary gets the full width
const TopSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'flex-start',
  justifyContent: 'space-between',
  gap: theme.spacing.medium,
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
  marginLeft: 'auto',
}))

const BoxSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: theme.spacing.xsmall,
  paddingTop: theme.spacing.small,
  borderTop: theme.borders.hairline,
}))

const BoxFactsSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  minWidth: 0,
}))

const ValueSC = styled.span({ overflowWrap: 'anywhere' })

const ProblemSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'flex',
  alignItems: 'flex-start',
  gap: theme.spacing.xsmall,
  color: theme.colors['text-light'],
  '& svg': { flexShrink: 0, marginTop: 2 },
  '& strong': { fontWeight: 600, color: theme.colors.text },
}))
