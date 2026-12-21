import {
  AddIcon,
  BotIcon,
  Button,
  CloseIcon,
  EmptyState,
  EventScheduleIcon,
  IconFrame,
  ToolsIcon,
  Tooltip,
  WebhooksIcon,
} from '@pluralsh/design-system'
import {
  PanelHeaderSC,
  SidePanelContent,
} from 'components/ai/chatbot/SidePanelShared'
import { PanelRailButton, PanelRailSC } from 'components/layout/PanelRail'
import { PanelTabSC, PanelTabStripSC } from 'components/layout/PanelTabs'
import {
  SidePanel,
  useTopLevelSidePanel,
} from 'components/layout/TopLevelSidePanelState'
import { TRUNCATE } from 'components/utils/truncate'
import { useWorkbenchQuery } from 'generated/graphql'
import {
  ReactElement,
  ReactNode,
  useCallback,
  useEffect,
  useState,
} from 'react'
import { matchPath, useLocation, useNavigate } from 'react-router-dom'
import {
  getWorkbenchChatbotCreateAbsPath,
  getWorkbenchChatbotEditAbsPath,
  getWorkbenchCronScheduleCreateAbsPath,
  getWorkbenchCronScheduleEditAbsPath,
  getWorkbenchWebhookTriggerCreateAbsPath,
  getWorkbenchWebhookTriggerEditAbsPath,
  WORKBENCH_ABS_PATH_MATCHER,
  WORKBENCH_DEVBOX_INSTANCE_ABS_PATH,
  WORKBENCH_PARAM_ID,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { fromNow } from 'utils/datetime'
import {
  getWorkbenchToolLabel,
  WorkbenchToolIcon,
} from '../tools/workbenchToolsUtils'
import {
  chatProviderConnectionIcon,
  formatChatbotChannelLabel,
} from './chatbots/utils'
import { useWorkbenchTriggersSummary } from './WorkbenchSidePanel'
import { WorkbenchStoredPromptMarkdown } from './WorkbenchStoredPromptMarkdown'
import { WorkbenchToolsEditModal } from './WorkbenchToolsEditModal'
import { getWebhookIcon } from './webhooks/utils'

const SIDE_PANEL_TYPE: SidePanel = 'workbench'
const OPEN_KEY = 'plural-workbench-panel-open'

export type WorkbenchPanelTab = 'tools' | 'webhooks' | 'crons' | 'chatbots'

// the workbench menu's icons for the same things
const PANEL_TABS: {
  key: WorkbenchPanelTab
  label: string
  addLabel: string
  icon: ReactElement
}[] = [
  {
    key: 'tools',
    label: 'Tools',
    addLabel: 'Add tools',
    icon: <ToolsIcon size={14} />,
  },
  {
    key: 'webhooks',
    label: 'Webhooks',
    addLabel: 'Add webhook',
    icon: <WebhooksIcon size={14} />,
  },
  {
    key: 'crons',
    label: 'Cron schedules',
    addLabel: 'Add cron',
    icon: <EventScheduleIcon size={14} />,
  },
  {
    key: 'chatbots',
    label: 'Chatbots',
    addLabel: 'Add chatbot',
    icon: <BotIcon size={14} />,
  },
]

const isPanelTab = (tab: Nullable<string>): tab is WorkbenchPanelTab =>
  PANEL_TABS.some((t) => t.key === tab)

// at most this many tools show in the rail, the rest behind a "+N"
const RAIL_TOOLS_MAX = 5

// The workbench's tools, webhooks, crons and chatbots live in the app's
// top-level side panel, like a devbox's tools. The panel remembers whether it
// was left open, and its tab is shared with the rail that opens it.
export function useWorkbenchPanel() {
  const { sidePanel, setSidePanel, closeSidePanel, panelTabs, setPanelTab } =
    useTopLevelSidePanel()
  const tabParam = panelTabs[SIDE_PANEL_TYPE]?.tab

  const setOpen = useCallback(
    (open: boolean) => {
      localStorage.setItem(OPEN_KEY, `${open}`)
      if (open) setSidePanel(SIDE_PANEL_TYPE)
      else closeSidePanel(SIDE_PANEL_TYPE)
    },
    [setSidePanel, closeSidePanel]
  )
  const setTab = useCallback(
    (tab: WorkbenchPanelTab) => setPanelTab(SIDE_PANEL_TYPE, { tab }),
    [setPanelTab]
  )

  return {
    isOpen: sidePanel === SIDE_PANEL_TYPE,
    setOpen,
    tab: isPanelTab(tabParam) ? tabParam : 'tools',
    setTab,
  }
}

// reopens the panel on the workbench's pages if it was left open, closing it
// on leaving them
export function useWorkbenchPanelAutoOpen(workbenchId: string) {
  const { setSidePanel, closeSidePanel } = useTopLevelSidePanel()
  useEffect(() => {
    if (!workbenchId) return
    if (localStorage.getItem(OPEN_KEY) === 'true') setSidePanel(SIDE_PANEL_TYPE)
    return () => closeSidePanel(SIDE_PANEL_TYPE)
  }, [workbenchId, setSidePanel, closeSidePanel])
}

// The panel's tabs while it's closed, with the workbench's tools stacked below
// them so what the workbench can use stays in view
export function WorkbenchPanelRail({ workbenchId }: { workbenchId: string }) {
  const { pathname } = useLocation()
  const { isOpen, setOpen, setTab } = useWorkbenchPanel()
  const { tools } = useWorkbenchTriggersSummary(workbenchId)
  // a devbox instance has its own rail and panel
  if (isOpen || matchPath(WORKBENCH_DEVBOX_INSTANCE_ABS_PATH, pathname))
    return null

  const open = (tab: WorkbenchPanelTab) => {
    setTab(tab)
    setOpen(true)
  }
  const hiddenTools = tools.length - RAIL_TOOLS_MAX

  return (
    <RailSC>
      {PANEL_TABS.map((t) => (
        <PanelRailButton
          key={t.key}
          label={t.label}
          tooltipPlacement="left"
          onClick={() => open(t.key)}
        >
          {t.icon}
        </PanelRailButton>
      ))}
      {tools.length > 0 && (
        <>
          <DividerSC />
          <StackSC>
            {tools.slice(0, RAIL_TOOLS_MAX).map((tool) => (
              <Tooltip
                key={tool.id}
                label={tool.name}
                placement="left"
              >
                <CoinSC
                  type="button"
                  aria-label={tool.name}
                  onClick={() => open('tools')}
                >
                  <WorkbenchToolIcon
                    type={tool.tool}
                    provider={tool.cloudConnection?.provider}
                  />
                </CoinSC>
              </Tooltip>
            ))}
            {hiddenTools > 0 && (
              <Tooltip
                label={`${hiddenTools} more tools`}
                placement="left"
              >
                <MoreButtonSC
                  type="button"
                  aria-label={`${hiddenTools} more tools`}
                  onClick={() => open('tools')}
                >
                  +{hiddenTools}
                </MoreButtonSC>
              </Tooltip>
            )}
          </StackSC>
        </>
      )}
    </RailSC>
  )
}

export function WorkbenchPanelContent() {
  // the panel renders outside the workbench's routes, so useParams can't see it
  const { pathname } = useLocation()
  const navigate = useNavigate()
  const workbenchId =
    matchPath(`${WORKBENCH_ABS_PATH_MATCHER}/*`, pathname)?.params[
      WORKBENCH_PARAM_ID
    ] ?? ''
  const { setOpen, tab, setTab } = useWorkbenchPanel()
  const [toolsEditOpen, setToolsEditOpen] = useState(false)
  // shares the workbench page's query, for the tools modal
  const { data } = useWorkbenchQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-first',
  })
  const active = PANEL_TABS.find((t) => t.key === tab) ?? PANEL_TABS[0]

  const add = () => {
    switch (active.key) {
      case 'tools':
        return setToolsEditOpen(true)
      case 'webhooks':
        return navigate(getWorkbenchWebhookTriggerCreateAbsPath(workbenchId))
      case 'crons':
        return navigate(getWorkbenchCronScheduleCreateAbsPath(workbenchId))
      case 'chatbots':
        return navigate(getWorkbenchChatbotCreateAbsPath(workbenchId))
    }
  }

  return (
    <SidePanelContent>
      <PanelHeaderSC>
        <PanelTabStripSC role="tablist">
          {PANEL_TABS.map((t) => {
            const selected = t.key === active.key
            const button = (
              <PanelTabSC
                key={t.key}
                type="button"
                role="tab"
                aria-selected={selected}
                aria-label={t.label}
                $selected={selected}
                onClick={() => setTab(t.key)}
              >
                {t.icon}
                {selected && <span>{t.label}</span>}
              </PanelTabSC>
            )
            return selected ? (
              button
            ) : (
              <Tooltip
                key={t.key}
                label={t.label}
                placement="bottom"
              >
                {button}
              </Tooltip>
            )
          })}
        </PanelTabStripSC>
        <HeaderActionsSC>
          <Button
            xsmall
            startIcon={<AddIcon size={12} />}
            disabled={!workbenchId}
            onClick={add}
          >
            {active.addLabel}
          </Button>
          <IconFrame
            clickable
            icon={<CloseIcon />}
            onClick={() => setOpen(false)}
            tooltip="Close panel"
          />
        </HeaderActionsSC>
      </PanelHeaderSC>
      <PanelBodySC>
        {workbenchId && (
          <WorkbenchPanelList
            workbenchId={workbenchId}
            tab={active.key}
            onOpenToolsEdit={() => setToolsEditOpen(true)}
          />
        )}
      </PanelBodySC>
      <WorkbenchToolsEditModal
        workbench={data?.workbench}
        open={toolsEditOpen}
        onClose={() => setToolsEditOpen(false)}
      />
    </SidePanelContent>
  )
}

const EMPTY_MESSAGES: Record<WorkbenchPanelTab, string> = {
  tools: 'No tools yet',
  webhooks: 'No webhooks yet',
  crons: 'No cron schedules yet',
  chatbots: 'No chatbots yet',
}

// a tab's items, each editing it on click
function WorkbenchPanelList({
  workbenchId,
  tab,
  onOpenToolsEdit,
}: {
  workbenchId: string
  tab: WorkbenchPanelTab
  onOpenToolsEdit: () => void
}) {
  const navigate = useNavigate()
  const { tools, webhooks, crons, chatbots } =
    useWorkbenchTriggersSummary(workbenchId)

  const rows: PanelRowProps[] = (() => {
    switch (tab) {
      case 'tools':
        return tools.map((tool) => ({
          key: tool.id,
          icon: (
            <WorkbenchToolIcon
              type={tool.tool}
              provider={tool.cloudConnection?.provider}
            />
          ),
          title: tool.name,
          meta: getWorkbenchToolLabel(
            tool.tool,
            tool.cloudConnection?.provider
          ),
          inline: true,
          onClick: onOpenToolsEdit,
        }))
      case 'webhooks':
        return webhooks.map((webhook) => ({
          key: webhook.id,
          icon: getWebhookIcon(webhook),
          title: webhook.name ?? webhook.webhook?.name ?? 'Webhook',
          prompt: webhook.prompt,
          onClick: () =>
            navigate(
              getWorkbenchWebhookTriggerEditAbsPath({
                workbenchId,
                webhookId: webhook.id,
              })
            ),
        }))
      case 'crons':
        return crons.map((cron) => ({
          key: cron.id,
          icon: <EventScheduleIcon />,
          title: cron.crontab ?? 'Cron schedule',
          mono: true,
          meta: cron.nextRunAt ? `Next run ${fromNow(cron.nextRunAt)}` : null,
          prompt: cron.prompt,
          onClick: () =>
            navigate(
              getWorkbenchCronScheduleEditAbsPath({
                workbenchId,
                cronId: cron.id,
              })
            ),
        }))
      case 'chatbots':
        return chatbots.map((chatbot) => ({
          key: chatbot.id,
          icon: chatProviderConnectionIcon(chatbot.chatConnection?.type),
          title:
            formatChatbotChannelLabel({
              type: chatbot.chatConnection?.type,
              channel: chatbot.channel,
            }) ?? chatbot.channel,
          meta: chatbot.chatConnection?.name,
          inline: true,
          onClick: () =>
            navigate(
              getWorkbenchChatbotEditAbsPath({
                workbenchId,
                chatbotId: chatbot.id,
              })
            ),
        }))
    }
  })()

  if (rows.length === 0) return <EmptyState message={EMPTY_MESSAGES[tab]} />

  return (
    <ListSC>
      {rows.map(({ key, ...row }) => (
        <PanelRow
          key={key}
          {...row}
        />
      ))}
    </ListSC>
  )
}

type PanelRowProps = {
  key: string
  icon: ReactNode
  title: string
  mono?: boolean
  meta?: Nullable<string>
  // the meta beside the title, on one line, for rows with nothing more to show
  inline?: boolean
  prompt?: Nullable<string>
  onClick: () => void
}

function PanelRow({
  icon,
  title,
  mono,
  meta,
  inline,
  prompt,
  onClick,
}: Omit<PanelRowProps, 'key'>) {
  const trimmedPrompt = prompt?.trim()

  return (
    <RowSC $inline={!!inline}>
      <RowButtonSC
        type="button"
        aria-label={`Edit ${title}`}
        onClick={onClick}
      />
      <RowIconSC>{icon}</RowIconSC>
      {inline ? (
        <RowLineSC>
          <RowTitleSC $mono={!!mono}>{title}</RowTitleSC>
          {meta && <RowMetaSC>{meta}</RowMetaSC>}
        </RowLineSC>
      ) : (
        <RowBodySC>
          <RowTitleSC $mono={!!mono}>{title}</RowTitleSC>
          {meta && <RowMetaSC>{meta}</RowMetaSC>}
          {trimmedPrompt && (
            <RowPromptSC>
              <WorkbenchStoredPromptMarkdown
                text={trimmedPrompt}
                density="sidePanel"
                clampLines={2}
              />
            </RowPromptSC>
          )}
        </RowBodySC>
      )}
    </RowSC>
  )
}

const RailSC = styled(PanelRailSC)({ alignSelf: 'stretch' })

const DividerSC = styled.div(({ theme }) => ({
  alignSelf: 'stretch',
  borderTop: theme.borders.hairline,
  flexShrink: 0,
  margin: `${theme.spacing.xsmall} ${theme.spacing.xxsmall}`,
}))

const STACK_ICON_SIZE = 16
// how far each icon tucks under the one below it
const STACK_OVERLAP = 4

// the tools overlapping like an avatar stack
const StackSC = styled.div({
  alignItems: 'center',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  isolation: 'isolate',
})

// a bare tool icon; the hovered one rises to the top of the stack
const CoinSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  alignItems: 'center',
  color: theme.colors['icon-light'],
  cursor: 'pointer',
  display: 'flex',
  flexShrink: 0,
  height: STACK_ICON_SIZE,
  justifyContent: 'center',
  position: 'relative',
  transition: 'transform 0.1s ease',
  width: STACK_ICON_SIZE,
  '&:not(:first-child)': { marginTop: -STACK_OVERLAP },
  '& svg': { height: STACK_ICON_SIZE, width: STACK_ICON_SIZE },
  '&:hover': { transform: 'scale(1.15)', zIndex: 1 },
  '&:focus-visible': {
    borderRadius: theme.borderRadiuses.medium,
    outline: theme.borders['outline-focused'],
    zIndex: 1,
  },
  '@media (prefers-reduced-motion: reduce)': { transition: 'none' },
}))

// clear of the icons above it, so it isn't read as one of them
const MoreButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.caption,
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors['text-xlight'],
  cursor: 'pointer',
  flexShrink: 0,
  fontSize: 10,
  marginTop: theme.spacing.xxsmall,
  padding: `0 ${theme.spacing.xxsmall}`,
  '&:hover': { color: theme.colors.text },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const HeaderActionsSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.small,
  marginLeft: theme.spacing.small,
}))

const PanelBodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  minHeight: 0,
  overflow: 'auto',
  padding: theme.spacing.small,
}))

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
}))

// Inset, rounded rows like the nav's; the hover and the click are the edit
// affordance. The row's button sits under its content, which can render links
// of its own (in the prompt), so the content only previews and the whole row
// edits.
const RowSC = styled.div<{ $inline: boolean }>(({ theme, $inline }) => ({
  alignItems: $inline ? 'center' : 'flex-start',
  borderRadius: theme.borderRadiuses.medium,
  display: 'flex',
  gap: theme.spacing.small,
  padding: $inline
    ? `${theme.spacing.xsmall} ${theme.spacing.small}`
    : theme.spacing.small,
  position: 'relative',
  '& > :not(button)': { pointerEvents: 'none', position: 'relative' },
  '&:hover': { backgroundColor: theme.colors['fill-zero-hover'] },
}))

const RowButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  borderRadius: 'inherit',
  cursor: 'pointer',
  inset: 0,
  position: 'absolute',
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const RowIconSC = styled.span({
  alignItems: 'center',
  display: 'flex',
  flexShrink: 0,
  height: 20,
  justifyContent: 'center',
  width: 20,
  '& svg': { maxHeight: 16, maxWidth: 16 },
})

// a title and its meta on one line, the meta truncating first
const RowLineSC = styled.span(({ theme }) => ({
  alignItems: 'baseline',
  display: 'flex',
  flex: 1,
  gap: theme.spacing.small,
  minWidth: 0,
  '& > :first-child': { flexShrink: 0, maxWidth: '60%' },
}))

const RowBodySC = styled.span(({ theme }) => ({
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
  minWidth: 0,
}))

const RowTitleSC = styled.span<{ $mono: boolean }>(({ theme, $mono }) => ({
  ...theme.partials.text.body2,
  ...($mono && theme.partials.text.mono),
  ...TRUNCATE,
  color: theme.colors.text,
  lineHeight: '20px',
}))

const RowMetaSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...TRUNCATE,
  color: theme.colors['text-xlight'],
}))

const RowPromptSC = styled.span(({ theme }) => ({
  color: theme.colors['text-light'],
  marginTop: theme.spacing.xxsmall,
}))
