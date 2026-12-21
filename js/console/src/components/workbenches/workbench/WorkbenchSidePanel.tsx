import {
  AddIcon,
  Button,
  CaretRightIcon,
  Flex,
  IconFrame,
  PencilIcon,
} from '@pluralsh/design-system'
import { useWorkbenchTriggersSummaryQuery } from 'generated/graphql'
import { isEmpty } from 'lodash'
import { PropsWithChildren, useMemo } from 'react'
import { useNavigate } from 'react-router-dom'
import styled from 'styled-components'
import { mapExistingNodes } from 'utils/graphql'
import { TRUNCATE } from 'components/utils/truncate'
import {
  getWorkbenchChatbotCreateAbsPath,
  getWorkbenchChatbotEditAbsPath,
  getWorkbenchCronScheduleCreateAbsPath,
  getWorkbenchWebhookTriggerCreateAbsPath,
  getWorkbenchWebhookTriggerEditAbsPath,
} from 'routes/workbenchesRoutesConsts'
import { getWebhookIcon } from './webhooks/utils'
import { WorkbenchToolIcon } from '../tools/workbenchToolsUtils'
import { WorkbenchSidePanelCron } from './WorkbenchSidePanelCron'
import {
  chatProviderConnectionIcon,
  formatChatbotChannelLabel,
} from './chatbots/utils'

// shared by the right rail's shelf and the page sidebars
export const WORKBENCH_SIDEBAR_WIDTH = 250

// the tools, webhooks, chatbots and crons configured on a workbench
export function useWorkbenchTriggersSummary(workbenchId: string) {
  const { data } = useWorkbenchTriggersSummaryQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })

  const workbench = data?.workbench
  const tools = useMemo(
    () =>
      (workbench?.tools ?? []).filter((t): t is NonNullable<typeof t> => !!t),
    [workbench]
  )
  const crons = useMemo(() => mapExistingNodes(workbench?.crons), [workbench])
  const webhooks = useMemo(
    () => mapExistingNodes(workbench?.webhooks),
    [workbench]
  )
  const chatbots = useMemo(
    () => mapExistingNodes(workbench?.chatbots),
    [workbench]
  )

  return { tools, crons, webhooks, chatbots }
}

// the expanded shelf of the right rail
export function WorkbenchSidePanel({
  workbenchId,
  onOpenToolsEdit,
  onCollapse,
}: {
  workbenchId: string
  onOpenToolsEdit: () => void
  onCollapse: () => void
}) {
  const navigate = useNavigate()
  const { tools, crons, webhooks, chatbots } =
    useWorkbenchTriggersSummary(workbenchId)

  const hasTools = !isEmpty(tools)
  const hasCrons = !isEmpty(crons)
  const hasWebhooks = !isEmpty(webhooks)
  const hasChatbots = !isEmpty(chatbots)

  return (
    <WrapperSC>
      <ContentSC>
        <SectionSC $first>
          <HeaderSC>
            <Flex
              align="center"
              gap="xsmall"
            >
              <IconFrame
                clickable
                size="small"
                icon={<CaretRightIcon size={12} />}
                tooltip="Collapse"
                onClick={onCollapse}
              />
              <span>Tools</span>
            </Flex>
            <IconFrame
              clickable
              size="small"
              icon={<AddIcon size={12} />}
              tooltip="Add or remove tools"
              onClick={onOpenToolsEdit}
            />
          </HeaderSC>
          {hasTools ? (
            <Flex
              gap="xxsmall"
              direction="column"
            >
              {tools.map((tool) => (
                <Flex
                  key={tool.id}
                  gap="xsmall"
                  align="center"
                >
                  <ItemIconContainerSC>
                    <IconFrame
                      icon={
                        <WorkbenchToolIcon
                          type={tool.tool}
                          provider={tool.cloudConnection?.provider}
                        />
                      }
                      size="xsmall"
                    />
                  </ItemIconContainerSC>
                  <ItemNameSC>{tool.name}</ItemNameSC>
                </Flex>
              ))}
            </Flex>
          ) : (
            <ButtonSC
              small
              startIcon={<AddIcon size={12} />}
              tertiary
              onClick={onOpenToolsEdit}
            >
              Add tools
            </ButtonSC>
          )}
        </SectionSC>
        <SectionSC>
          <HeaderSC>
            <span>Webhooks</span>
            {hasWebhooks && (
              <IconFrame
                clickable
                size="small"
                icon={<AddIcon size={12} />}
                tooltip="Add webhook"
                onClick={() =>
                  navigate(getWorkbenchWebhookTriggerCreateAbsPath(workbenchId))
                }
              />
            )}
          </HeaderSC>
          {hasWebhooks ? (
            <Flex
              gap="xxsmall"
              direction="column"
            >
              {webhooks.map((webhook) => (
                <WorkbenchSidePanelEditRow
                  key={webhook.id}
                  onClick={() =>
                    navigate(
                      getWorkbenchWebhookTriggerEditAbsPath({
                        workbenchId,
                        webhookId: webhook.id,
                      })
                    )
                  }
                >
                  <ItemIconContainerSC>
                    <IconFrame
                      icon={getWebhookIcon(webhook)}
                      size="xsmall"
                    />
                  </ItemIconContainerSC>
                  <ItemNameSC>{webhook.name}</ItemNameSC>
                </WorkbenchSidePanelEditRow>
              ))}
            </Flex>
          ) : (
            <ButtonSC
              small
              startIcon={<AddIcon size={12} />}
              tertiary
              onClick={() =>
                navigate(getWorkbenchWebhookTriggerCreateAbsPath(workbenchId))
              }
            >
              Add webhook
            </ButtonSC>
          )}
        </SectionSC>
        <SectionSC>
          <HeaderSC>
            <span>Chatbots</span>
            {hasChatbots && (
              <IconFrame
                clickable
                size="small"
                icon={<AddIcon size={12} />}
                tooltip="Add chatbot"
                onClick={() =>
                  navigate(getWorkbenchChatbotCreateAbsPath(workbenchId))
                }
              />
            )}
          </HeaderSC>
          {hasChatbots ? (
            <Flex
              gap="xxsmall"
              direction="column"
            >
              {chatbots.map((chatbot) => (
                <WorkbenchSidePanelEditRow
                  key={chatbot.id}
                  onClick={() =>
                    navigate(
                      getWorkbenchChatbotEditAbsPath({
                        workbenchId,
                        chatbotId: chatbot.id,
                      })
                    )
                  }
                >
                  <ItemIconContainerSC>
                    <IconFrame
                      icon={chatProviderConnectionIcon(
                        chatbot.chatConnection?.type
                      )}
                      size="xsmall"
                    />
                  </ItemIconContainerSC>
                  <ItemNameSC>
                    {formatChatbotChannelLabel({
                      type: chatbot.chatConnection?.type,
                      channel: chatbot.channel,
                    })}
                  </ItemNameSC>
                </WorkbenchSidePanelEditRow>
              ))}
            </Flex>
          ) : (
            <ButtonSC
              small
              startIcon={<AddIcon size={12} />}
              tertiary
              onClick={() =>
                navigate(getWorkbenchChatbotCreateAbsPath(workbenchId))
              }
            >
              Add chatbot
            </ButtonSC>
          )}
        </SectionSC>
        <SectionSC>
          <HeaderSC>
            <span>Cron schedules</span>
            {hasCrons && (
              <IconFrame
                clickable
                size="small"
                icon={<AddIcon size={12} />}
                tooltip="Add cron schedule"
                onClick={() =>
                  navigate(getWorkbenchCronScheduleCreateAbsPath(workbenchId))
                }
              />
            )}
          </HeaderSC>
          {hasCrons ? (
            <Flex
              gap="xxsmall"
              flexWrap="nowrap"
              width="100%"
              direction="column"
            >
              {crons.map((cron) => (
                <WorkbenchSidePanelCron
                  key={cron.id}
                  cron={cron}
                  workbenchId={workbenchId}
                />
              ))}
            </Flex>
          ) : (
            <ButtonSC
              small
              startIcon={<AddIcon size={12} />}
              tertiary
              onClick={() =>
                navigate(getWorkbenchCronScheduleCreateAbsPath(workbenchId))
              }
            >
              Add cron schedule
            </ButtonSC>
          )}
        </SectionSC>
      </ContentSC>
    </WrapperSC>
  )
}

const WrapperSC = styled.div(({ theme }) => ({
  alignSelf: 'stretch',
  backgroundColor: theme.colors['fill-accent'],
  borderLeft: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  height: '100%',
  maxWidth: WORKBENCH_SIDEBAR_WIDTH,
  minHeight: 0,
  minWidth: WORKBENCH_SIDEBAR_WIDTH,
  overflow: 'hidden',
  width: WORKBENCH_SIDEBAR_WIDTH,
}))

const ContentSC = styled.div(({ theme }) => ({
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.large,
  minHeight: 0,
  overflowX: 'hidden',
  overflowY: 'auto',
  padding: theme.spacing.medium,
  WebkitOverflowScrolling: 'touch',
}))

const SectionSC = styled.div<{ $first?: boolean }>(({ theme, $first }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,

  ...(!$first && {
    borderTop: theme.borders.hairline,
    paddingTop: theme.spacing.medium,
  }),
}))

const HeaderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
}))

const ButtonSC = styled(Button)(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.caption,
  alignSelf: 'start',
  color: theme.colors['text-xlight'],
  padding: 0,

  '&:hover': {
    ...theme.partials.reset.button,
    ...theme.partials.text.caption,
    color: theme.colors['text-light'],
  },
}))

const ItemIconContainerSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  width: 20,
  height: 20,
})

const ItemNameSC = styled.span(({ theme }) => ({
  ...TRUNCATE,
  color: theme.colors['text-light'],
  flex: 1,
  minWidth: 0,
}))

export function WorkbenchSidePanelEditRow({
  onClick,
  children,
}: PropsWithChildren<{
  onClick: () => void
}>) {
  return (
    <EditRowButtonSC
      type="button"
      onClick={onClick}
    >
      {children}
      <Flex
        className="icon-container"
        alignItems="center"
        justifyContent="center"
        height={24}
        width={24}
      >
        <PencilIcon size={12} />
      </Flex>
    </EditRowButtonSC>
  )
}

const EditRowButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  alignItems: 'center',
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.xsmall,

  '& > .icon-container': {
    opacity: 0,
    transition: 'opacity 0.15s ease',
  },

  '&:hover > *': {
    color: theme.colors.text,
  },

  '&:hover > .icon-container': {
    opacity: 1,
  },
}))
