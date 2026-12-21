import { CaretLeftIcon, ClockIcon, IconFrame } from '@pluralsh/design-system'
import usePersistedState from 'components/hooks/usePersistedState'
import { Fragment, ReactNode } from 'react'
import { useNavigate } from 'react-router-dom'
import {
  getWorkbenchChatbotEditAbsPath,
  getWorkbenchCronScheduleEditAbsPath,
  getWorkbenchWebhookTriggerEditAbsPath,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { WorkbenchToolIcon } from '../tools/workbenchToolsUtils'
import {
  chatProviderConnectionIcon,
  formatChatbotChannelLabel,
} from './chatbots/utils'
import {
  WorkbenchSidePanel,
  useWorkbenchTriggersSummary,
} from './WorkbenchSidePanel'
import { getWebhookIcon } from './webhooks/utils'

export const WORKBENCH_RAIL_COLLAPSED_WIDTH = 48
const WORKBENCH_RAIL_EXPANDED_WIDTH = 250

// Tools, webhooks, chatbots and crons, docked to the right of every workbench
// page. Collapsed it's a strip of icons, grouped by dividers; expanded it's a
// shelf listing them in full. Which one is remembered.
export function WorkbenchRightRail({
  workbenchId,
  onOpenToolsEdit,
}: {
  workbenchId: string
  onOpenToolsEdit: () => void
}) {
  const [collapsed, setCollapsed] = usePersistedState(
    'workbench-right-rail-collapsed',
    true
  )

  return (
    <RailSC
      $width={
        collapsed
          ? WORKBENCH_RAIL_COLLAPSED_WIDTH
          : WORKBENCH_RAIL_EXPANDED_WIDTH
      }
    >
      {collapsed ? (
        <CollapsedRail
          workbenchId={workbenchId}
          onOpenToolsEdit={onOpenToolsEdit}
          onExpand={() => setCollapsed(false)}
        />
      ) : (
        <WorkbenchSidePanel
          workbenchId={workbenchId}
          onOpenToolsEdit={onOpenToolsEdit}
          onCollapse={() => setCollapsed(true)}
        />
      )}
    </RailSC>
  )
}

function CollapsedRail({
  workbenchId,
  onOpenToolsEdit,
  onExpand,
}: {
  workbenchId: string
  onOpenToolsEdit: () => void
  onExpand: () => void
}) {
  const navigate = useNavigate()
  const { tools, webhooks, chatbots, crons } =
    useWorkbenchTriggersSummary(workbenchId)

  const groups: { key: string; items: ReactNode[] }[] = [
    {
      key: 'tools',
      items: tools.map((tool) => (
        <IconFrame
          key={tool.id}
          clickable
          size="medium"
          tooltip={tool.name}
          tooltipProps={{ placement: 'left' }}
          icon={
            <WorkbenchToolIcon
              type={tool.tool}
              provider={tool.cloudConnection?.provider}
            />
          }
          onClick={onOpenToolsEdit}
        />
      )),
    },
    {
      key: 'webhooks',
      items: webhooks.map((webhook) => (
        <IconFrame
          key={webhook.id}
          clickable
          size="medium"
          tooltip={webhook.name}
          tooltipProps={{ placement: 'left' }}
          icon={getWebhookIcon(webhook)}
          onClick={() =>
            navigate(
              getWorkbenchWebhookTriggerEditAbsPath({
                workbenchId,
                webhookId: webhook.id,
              })
            )
          }
        />
      )),
    },
    {
      key: 'chatbots',
      items: chatbots.map((chatbot) => (
        <IconFrame
          key={chatbot.id}
          clickable
          size="medium"
          tooltip={formatChatbotChannelLabel({
            type: chatbot.chatConnection?.type,
            channel: chatbot.channel,
          })}
          tooltipProps={{ placement: 'left' }}
          icon={chatProviderConnectionIcon(chatbot.chatConnection?.type)}
          onClick={() =>
            navigate(
              getWorkbenchChatbotEditAbsPath({
                workbenchId,
                chatbotId: chatbot.id,
              })
            )
          }
        />
      )),
    },
    {
      key: 'crons',
      items: crons.map((cron) => (
        <IconFrame
          key={cron.id}
          clickable
          size="medium"
          tooltip={cron.crontab}
          tooltipProps={{ placement: 'left' }}
          icon={<ClockIcon />}
          onClick={() =>
            navigate(
              getWorkbenchCronScheduleEditAbsPath({
                workbenchId,
                cronId: cron.id,
              })
            )
          }
        />
      )),
    },
  ].filter(({ items }) => items.length > 0)

  return (
    <CollapsedSC>
      <IconFrame
        clickable
        size="medium"
        tooltip="Expand"
        tooltipProps={{ placement: 'left' }}
        icon={<CaretLeftIcon />}
        onClick={onExpand}
      />
      {groups.map(({ key, items }) => (
        <Fragment key={key}>
          <DividerSC />
          {items}
        </Fragment>
      ))}
    </CollapsedSC>
  )
}

const RailSC = styled.div<{ $width: number }>(({ theme, $width }) => ({
  alignSelf: 'stretch',
  backgroundColor: theme.colors['fill-accent'],
  boxSizing: 'border-box',
  flexShrink: 0,
  minHeight: 0,
  overflow: 'hidden',
  width: $width,
  transition: 'width 200ms ease-out',
  '@media (prefers-reduced-motion: reduce)': { transition: 'none' },
}))

const CollapsedSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  borderLeft: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
  height: '100%',
  overflowX: 'hidden',
  overflowY: 'auto',
  padding: theme.spacing.xsmall,
  width: WORKBENCH_RAIL_COLLAPSED_WIDTH,
}))

const DividerSC = styled.div(({ theme }) => ({
  alignSelf: 'stretch',
  borderTop: theme.borders.hairline,
  margin: `${theme.spacing.xxsmall}px ${theme.spacing.xsmall}px`,
}))
