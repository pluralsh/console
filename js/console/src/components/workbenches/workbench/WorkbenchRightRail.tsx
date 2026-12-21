import { CaretLeftIcon } from '@pluralsh/design-system'
import { PanelRailButton, PanelRailSC } from 'components/layout/PanelRail'
import usePersistedState from 'components/hooks/usePersistedState'
import { Fragment, ReactNode } from 'react'
import { useNavigate } from 'react-router-dom'
import {
  getWorkbenchChatbotEditAbsPath,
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

// the panel rail's 32px buttons, its padding on both sides and its border
const WORKBENCH_RAIL_COLLAPSED_WIDTH = 49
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

// at most this many icons per group, the rest behind a "+N" that opens the shelf
const RAIL_GROUP_MAX = 5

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
  const { tools, webhooks, chatbots } = useWorkbenchTriggersSummary(workbenchId)

  const groups: RailGroup[] = [
    {
      key: 'tools',
      noun: 'tools',
      items: tools.map((tool) => ({
        key: tool.id,
        label: tool.name,
        icon: (
          <WorkbenchToolIcon
            type={tool.tool}
            provider={tool.cloudConnection?.provider}
          />
        ),
        onClick: onOpenToolsEdit,
      })),
    },
    {
      key: 'webhooks',
      noun: 'webhooks',
      items: webhooks.map((webhook) => ({
        key: webhook.id,
        label: webhook.name ?? 'Webhook',
        icon: getWebhookIcon(webhook),
        onClick: () =>
          navigate(
            getWorkbenchWebhookTriggerEditAbsPath({
              workbenchId,
              webhookId: webhook.id,
            })
          ),
      })),
    },
    {
      key: 'chatbots',
      noun: 'chatbots',
      items: chatbots.map((chatbot) => ({
        key: chatbot.id,
        label:
          formatChatbotChannelLabel({
            type: chatbot.chatConnection?.type,
            channel: chatbot.channel,
          }) ?? 'Chatbot',
        icon: chatProviderConnectionIcon(chatbot.chatConnection?.type),
        onClick: () =>
          navigate(
            getWorkbenchChatbotEditAbsPath({
              workbenchId,
              chatbotId: chatbot.id,
            })
          ),
      })),
    },
  ].filter(({ items }) => items.length > 0)

  return (
    <CollapsedSC>
      <GroupsSC>
        {groups.map(({ key, noun, items }, i) => {
          const hidden = items.length - RAIL_GROUP_MAX
          return (
            <Fragment key={key}>
              {i > 0 && <DividerSC />}
              {items.slice(0, RAIL_GROUP_MAX).map((item) => (
                <PanelRailButton
                  key={item.key}
                  label={item.label}
                  tooltipPlacement="left"
                  onClick={item.onClick}
                >
                  {item.icon}
                </PanelRailButton>
              ))}
              {hidden > 0 && (
                <PanelRailButton
                  label={`${hidden} more ${noun}`}
                  tooltipPlacement="left"
                  onClick={onExpand}
                >
                  <MoreCountSC>+{hidden}</MoreCountSC>
                </PanelRailButton>
              )}
            </Fragment>
          )
        })}
      </GroupsSC>
      <DividerSC />
      <PanelRailButton
        label="Expand"
        tooltipPlacement="left"
        onClick={onExpand}
      >
        <CaretLeftIcon />
      </PanelRailButton>
    </CollapsedSC>
  )
}

type RailGroup = {
  key: string
  noun: string
  items: {
    key: string
    label: string
    icon: ReactNode
    onClick: () => void
  }[]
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

// the panel rail's own look; the expand button stays pinned to the bottom
const CollapsedSC = styled(PanelRailSC)({
  boxSizing: 'border-box',
  height: '100%',
  width: WORKBENCH_RAIL_COLLAPSED_WIDTH,
})

const GroupsSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  minHeight: 0,
  overflowX: 'hidden',
  overflowY: 'auto',
}))

const DividerSC = styled.div(({ theme }) => ({
  alignSelf: 'stretch',
  borderTop: theme.borders.hairline,
  flexShrink: 0,
  margin: `${theme.spacing.xxsmall} ${theme.spacing.xxsmall}`,
}))

const MoreCountSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
}))
