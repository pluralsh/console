import {
  ArrowTopRightIcon,
  Button,
  Card,
  CircleDashIcon,
  Flex,
  IconFrame,
  Markdown,
  SpinnerAlt,
  Toast,
  TrashCanIcon,
  useSetBreadcrumbs,
} from '@pluralsh/design-system'
import { SimpleAccordion } from 'components/ai/chatbot/multithread/MultiThreadViewerMessage'
import { PanelRail } from 'components/layout/PanelRail'
import { GqlError, type GqlErrorType } from 'components/utils/Alert'
import { AgentTodosTimeline } from 'components/ai/common/AgentTodosTimeline'
import { prettifyPrompt } from 'components/utils/contentEditableChips'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders.tsx'
import { TRUNCATE } from 'components/utils/truncate'
import { StretchedFlex } from 'components/utils/StretchedFlex.tsx'
import { StackedText } from 'components/utils/table/StackedText'
import { Body2P } from 'components/utils/typography/Text.tsx'
import {
  AgentRunFragment,
  AgentRunnerType,
  AgentRunMode,
  AgentRunStatus,
  useAgentRunDeltaSubscription,
  useAgentRunQuery,
  useApproveAgentRunMutation,
  useCancelAgentRunMutation,
  useCreateAgentRunPromptMutation,
  useSharedDevboxAgentRunQuery,
} from 'generated/graphql'
import { truncate } from 'lodash'
import { useEffect, useEffectEvent, useMemo, useRef, useState } from 'react'
import { Link, Navigate, useParams, useSearchParams } from 'react-router-dom'
import {
  AI_AGENT_RUNS_PARAM_RUN_ID,
  getAgentRunAbsPath,
} from 'routes/aiRoutesConsts'
import {
  WORKBENCHES_ABS_PATH,
  getAgentRunThreadPath,
  shouldOpenAgentRunThread,
} from 'routes/workbenchesRoutesConsts'
import styled, { useTheme } from 'styled-components'
import { useLogin } from 'components/contexts'
import { usePollWhileRunning } from 'components/workbenches/workbench/job/usePollWhileRunning'
import {
  ChatInputSimple,
  ChatInputSimpleRef,
} from '../../chatbot/input/ChatInput.tsx'
import { AIAgentRunDevboxButton } from './AIAgentRunDevboxButton.tsx'
import { AIAgentRunLocalButton } from './AIAgentRunLocalButton.tsx'
import { AIAgentRunMessages } from './AIAgentRunMessages.tsx'
import { AIAgentRunShareButton } from './AIAgentRunShareButton.tsx'
import { AgentRunMetadata } from './AIAgentRunSidecar.tsx'
import {
  AGENT_RUN_PANEL_TAB_ICONS,
  getAgentRunPanelTabs,
  useAgentRunPanel,
} from './AgentRunPanel.tsx'
import { hasAgentRunPanelContent } from './agentRunPanelUtils.ts'
import { AgentRunPullRequests } from './AgentRunPullRequests'
import { CancelDevboxRunDialog } from './CancelDevboxRunDialog'
import { AgentRunStatusChip } from './AgentRunStatusChip'
import { isNonNullable } from 'utils/isNonNullable'

const TERMINAL_AGENT_RUN_STATUSES = new Set<AgentRunStatus>([
  AgentRunStatus.Successful,
  AgentRunStatus.Failed,
  AgentRunStatus.Cancelled,
])
export const getAgentRunBreadcrumbs = (
  runId: string,
  prompt: string,
  tab?: string
) => {
  const prefix = getAgentRunAbsPath({ agentRunId: runId })
  return [
    { label: 'agent runs' },
    { label: prompt ? truncate(prompt, { length: 20 }) : '', url: prefix },
    ...(tab
      ? [{ label: tab, url: tab === 'pods' ? undefined : `${prefix}/${tab}` }]
      : []),
  ]
}

export function AIAgentRun() {
  const id = useParams()[AI_AGENT_RUNS_PARAM_RUN_ID] ?? ''
  const [params] = useSearchParams()
  const [confirmCancel, setConfirmCancel] = useState(false)
  const theme = useTheme()
  const { configuration } = useLogin()

  const [cancelAgentRun, { loading: cancelling, error: cancellingError }] =
    useCancelAgentRunMutation({
      variables: { id },
    })
  const [approveAgentRun, { loading: approving, error: approvingError }] =
    useApproveAgentRunMutation({
      variables: { id },
      refetchQueries: ['AgentRun', 'PendingApprovalAgentRuns'],
    })

  const { data, error, loading, startPolling, stopPolling, refetch } =
    useAgentRunQuery({
      variables: { id },
      fetchPolicy: 'cache-and-network',
      skip: !id,
    })

  const runLoading = !data && loading
  const run = data?.agentRun
  const devboxBacked = run?.runnerType === AgentRunnerType.Devbox
  const threadPath = devboxBacked ? getAgentRunThreadPath(run) : null
  // messages stream in separately, and the delta is normalized into this run,
  // so polling only covers missed socket events
  const isActive = !!run?.status && !TERMINAL_AGENT_RUN_STATUSES.has(run.status)
  useAgentRunDeltaSubscription({
    variables: { runId: id },
    skip: !id || !isActive,
  })
  usePollWhileRunning({ startPolling, stopPolling, refetch }, isActive)
  const showSidePanel = hasAgentRunPanelContent(run)
  const { isOpen, setOpen, setApproval } = useAgentRunPanel({
    hasContent: showSidePanel,
    loading: runLoading,
    key: id,
  })

  useEffect(() => {
    if (!id) return

    setApproval({
      onApprove: () => approveAgentRun(),
      approving,
    })

    return () => setApproval(null)
  }, [id, approving, setApproval, approveAgentRun])
  const isRunning =
    run?.status === AgentRunStatus.Running ||
    run?.status === AgentRunStatus.Pending

  const isCancellable =
    isRunning ||
    run?.status === AgentRunStatus.Babysitting ||
    (run?.status === AgentRunStatus.PendingApproval && !run.approvedAt)
  const isPromptConsuming =
    (run?.status === AgentRunStatus.PendingApproval && !run.approvedAt) ||
    run?.status === AgentRunStatus.Babysitting
  const canTerminalReprompt =
    !!run?.status &&
    TERMINAL_AGENT_RUN_STATUSES.has(run.status) &&
    run.mode !== AgentRunMode.Review &&
    ((devboxBacked &&
      !!run.devboxInstanceId &&
      !!run.devboxInstanceSessionId) ||
      (!!configuration?.objectStoreEnabled && !!run.upload?.session))
  const canReprompt =
    isPromptConsuming ||
    (run?.status === AgentRunStatus.Running && (run.approval || run.babysit)) ||
    canTerminalReprompt

  useSetBreadcrumbs(
    useMemo(
      () => getAgentRunBreadcrumbs(id, run?.prompt ?? ''),
      [id, run?.prompt]
    )
  )

  if (error?.graphQLErrors.length)
    return (
      <SharedDevboxRun
        id={id}
        originalError={error}
      />
    )

  if (error)
    return (
      <GqlError
        margin="large"
        error={error}
      />
    )

  if (threadPath && shouldOpenAgentRunThread(run?.status, params.get('view')))
    return (
      <Navigate
        to={threadPath}
        replace
      />
    )

  return (
    <>
      <StretchedFlex
        gap="small"
        height="100%"
        align="stretch"
      >
        <MainColumnSC>
          <WrapperSC>
            <Flex
              direction="column"
              flex={1}
              minWidth={0}
              height="100%"
              overflow="auto"
            >
              <StretchedFlex
                gap="medium"
                alignItems="start"
                css={{ paddingBottom: theme.spacing.medium }}
              >
                <StackedText
                  truncate
                  loading={runLoading}
                  first={run?.prompt}
                  firstPartialType="subtitle2"
                  firstColor="text"
                  second={run && <AgentRunMetadata run={run} />}
                  css={{ flex: 1, minWidth: 0 }}
                />
                <Flex
                  gap="small"
                  css={{ flexShrink: 0 }}
                >
                  {isCancellable && (
                    <Button
                      small
                      secondary
                      onClick={() =>
                        devboxBacked ? setConfirmCancel(true) : cancelAgentRun()
                      }
                      startIcon={<SpinnerAlt />}
                      loading={cancelling}
                    >
                      Cancel
                    </Button>
                  )}
                  {run?.upload?.session && (
                    <AIAgentRunLocalButton
                      runId={run.id}
                      repository={run.repository}
                    />
                  )}
                  {threadPath && (
                    <Button
                      small
                      secondary
                      as={Link}
                      to={threadPath}
                    >
                      Open devbox thread
                    </Button>
                  )}
                  {run && !devboxBacked && (
                    <AIAgentRunDevboxButton
                      runId={run.id}
                      runtimeType={run.runtime?.type}
                      hasSession={!!run.upload?.session}
                    />
                  )}
                  {run && <AIAgentRunShareButton runId={run?.id} />}
                </Flex>
              </StretchedFlex>

              {run?.error && (
                <GqlError
                  header="There was an error during this run."
                  error={run.error}
                  action={
                    <Button
                      as={Link}
                      to={WORKBENCHES_ABS_PATH}
                      endIcon={<ArrowTopRightIcon />}
                    >
                      Return to workbenches
                    </Button>
                  }
                />
              )}
              {run && !devboxBacked ? (
                <AIAgentRunMessages
                  key={run.id}
                  run={run}
                />
              ) : runLoading ? (
                <RectangleSkeleton
                  $width="100%"
                  $height={400}
                />
              ) : null}
              {run && canReprompt && (!devboxBacked || canTerminalReprompt) && (
                <AgentRunRepromptInput run={run} />
              )}
            </Flex>
          </WrapperSC>
        </MainColumnSC>
        {showSidePanel && !isOpen && (
          <PanelRail
            tabs={getAgentRunPanelTabs(run).map((tab) => ({
              key: tab,
              label: tab,
              icon: AGENT_RUN_PANEL_TAB_ICONS[tab](16),
            }))}
            onOpen={(tab) => setOpen(true, tab)}
          />
        )}
      </StretchedFlex>
      {confirmCancel && (
        <CancelDevboxRunDialog
          id={id}
          open
          close={() => setConfirmCancel(false)}
        />
      )}
      <Toast
        error={
          cancellingError
            ? 'Cancelling agent run failed'
            : 'Approving agent run failed'
        }
        show={!!cancellingError || !!approvingError}
        closeTimeout={5000}
        severity="danger"
        position="bottom"
        marginBottom="medium"
      >
        {(cancellingError || approvingError)?.message}
      </Toast>
    </>
  )
}

function SharedDevboxRun({
  id,
  originalError,
}: {
  id: string
  originalError: GqlErrorType
}) {
  const [params] = useSearchParams()
  const { data, loading } = useSharedDevboxAgentRunQuery({
    variables: { id },
    fetchPolicy: 'network-only',
  })
  if (loading)
    return (
      <RectangleSkeleton
        $height={160}
        $width="100%"
      />
    )
  const run = data?.sharedAgentRun
  if (!run || run.runnerType !== AgentRunnerType.Devbox)
    return (
      <GqlError
        margin="large"
        error={originalError}
      />
    )
  const threadPath = getAgentRunThreadPath(run)
  if (threadPath && shouldOpenAgentRunThread(run.status, params.get('view')))
    return (
      <Navigate
        to={threadPath}
        replace
      />
    )

  return (
    <WrapperSC>
      <Flex
        direction="column"
        gap="medium"
        align="flex-start"
        overflow="auto"
      >
        <AgentRunStatusChip status={run.status} />
        {threadPath && (
          <Button
            small
            secondary
            as={Link}
            to={threadPath}
          >
            Open devbox thread
          </Button>
        )}
        <Body2P>{run.prompt}</Body2P>
        {run.error && <GqlError error={run.error} />}
        {run.analysis?.summary && <Markdown text={run.analysis.summary} />}
        {run.analysis?.analysis && <Markdown text={run.analysis.analysis} />}
        <AgentTodosTimeline
          title="Implementation plan"
          todos={(run.todos ?? []).filter(isNonNullable).map((todo) => ({
            title: todo.title,
            description: todo.description,
            done: !!todo.done,
          }))}
        />
        {!!run.pullRequests?.length && (
          <AgentRunPullRequests
            pullRequests={run.pullRequests.filter(isNonNullable)}
          />
        )}
      </Flex>
    </WrapperSC>
  )
}

function AgentRunRepromptInput({ run }: { run: AgentRunFragment }) {
  const inputRef = useRef<Nullable<ChatInputSimpleRef>>(null)
  const canDispatchQueuedPromptRef = useRef(false)
  const queuedPromptInFlightRef = useRef<Nullable<string>>(null)
  const queuedPromptDispatchIdsRef = useRef<Set<string>>(new Set())
  const [prompt, setPrompt] = useState('')
  const [chatQueue, setChatQueue] = useState<{ id: string; message: string }[]>(
    []
  )
  const [createPrompt, { loading, error }] = useCreateAgentRunPromptMutation({
    refetchQueries: ['AgentRun', 'PendingApprovalAgentRuns'],
    awaitRefetchQueries: true,
  })
  const isRunning = run.status === AgentRunStatus.Running
  const isPromptConsuming =
    (run.status === AgentRunStatus.PendingApproval && !run.approvedAt) ||
    run.status === AgentRunStatus.Babysitting

  const resetInput = () => {
    setPrompt('')
    inputRef.current?.resetInput()
  }

  const enqueuePrompt = (message: string) => {
    setChatQueue((prev) => [...prev, { id: Math.random().toString(), message }])
    resetInput()
  }

  const createRunPrompt = (message: string, resetOnCompleted = false) => {
    createPrompt({
      variables: {
        id: run.id,
        prompt: message,
      },
    })
      .then(() => {
        if (resetOnCompleted) resetInput()
      })
      .catch(() => undefined)
  }

  const sendTopQueuePrompt = useEffectEvent(() => {
    if (
      !isPromptConsuming ||
      !canDispatchQueuedPromptRef.current ||
      loading ||
      !chatQueue.length
    )
      return

    const queuedPrompt = chatQueue[0]
    if (
      queuedPromptInFlightRef.current ||
      queuedPromptDispatchIdsRef.current.has(queuedPrompt.id)
    )
      return

    canDispatchQueuedPromptRef.current = false
    queuedPromptInFlightRef.current = queuedPrompt.id
    queuedPromptDispatchIdsRef.current.add(queuedPrompt.id)
    createPrompt({
      variables: {
        id: run.id,
        prompt: queuedPrompt.message,
      },
    })
      .then(() =>
        setChatQueue((prev) => prev.filter(({ id }) => id !== queuedPrompt.id))
      )
      .catch(() => undefined)
      .finally(() => {
        queuedPromptInFlightRef.current = null
      })
  })

  useEffect(() => {
    if (isRunning) canDispatchQueuedPromptRef.current = true
  }, [isRunning])

  useEffect(() => {
    sendTopQueuePrompt()
  }, [chatQueue, isPromptConsuming, loading, isRunning])

  const submitPrompt = () => {
    const content = prompt.trim()
    if (!content) return

    if (isRunning || chatQueue.length || loading) {
      enqueuePrompt(content)
      return
    }

    createRunPrompt(content, true)
  }

  return (
    <RepromptInputWrapperSC>
      {error && (
        <GqlError
          error={error}
          margin="small"
        />
      )}
      <div css={{ position: 'relative' }}>
        {!!chatQueue.length && (
          <QueueCardSC>
            <SimpleAccordion
              defaultOpen
              trigger={
                <Body2P $color="text-primary-disabled">{`${chatQueue.length} Queued`}</Body2P>
              }
              caret="right-quarter-mirror"
              triggerWrapperStyles={{
                justifyContent: 'flex-start',
                '.icon': { width: 10 },
              }}
            >
              {chatQueue.map(({ id, message }) => (
                <QueueItemSC key={id}>
                  <CircleDashIcon
                    size={14}
                    color="icon-light"
                  />
                  <Body2P
                    $color="text-light"
                    css={{ ...TRUNCATE, flex: 1 }}
                  >
                    {prettifyPrompt(message)}
                  </Body2P>
                  <IconFrame
                    clickable
                    size="small"
                    tooltip="Remove"
                    icon={<TrashCanIcon color="icon-danger" />}
                    onClick={() =>
                      setChatQueue(chatQueue.filter((m) => m.id !== id))
                    }
                  />
                </QueueItemSC>
              ))}
            </SimpleAccordion>
          </QueueCardSC>
        )}
        <ChatInputSimple
          ref={inputRef}
          bgColor="fill-zero-selected"
          placeholder={agentRunRepromptPlaceholder(run.status)}
          setValue={setPrompt}
          onSubmit={submitPrompt}
          loading={loading}
          allowSubmit={!!prompt.trim()}
          wrapperStyles={{ minHeight: 90 }}
        />
      </div>
    </RepromptInputWrapperSC>
  )
}

function agentRunRepromptPlaceholder(status: AgentRunStatus) {
  switch (status) {
    case AgentRunStatus.Running:
      return 'Send an additional message to this agent run.'
    case AgentRunStatus.Babysitting:
      return 'Ask the agent to follow up on the draft PR.'
    case AgentRunStatus.PendingApproval:
      return 'Have revisions to PR draft? Ask the agent here before you approve.'
    case AgentRunStatus.Successful:
    case AgentRunStatus.Failed:
    case AgentRunStatus.Cancelled:
      return 'Continue this agent run with a follow-up prompt.'
    default:
      return 'Send an additional message to this agent run.'
  }
}

const RepromptInputWrapperSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  paddingTop: theme.spacing.medium,
}))

const QueueItemSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  paddingTop: theme.spacing.xsmall,
}))

const QueueCardSC = styled(Card)(({ theme }) => ({
  position: 'absolute',
  bottom: '100%',
  left: theme.spacing.medium,
  right: theme.spacing.medium,
  zIndex: 1,
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
  border: theme.borders['fill-three'],
  borderBottomLeftRadius: 0,
  borderBottomRightRadius: 0,
  borderBottom: 'none',
  padding: `${theme.spacing.small} ${theme.spacing.medium}`,
}))

const MainColumnSC = styled.div({
  display: 'flex',
  justifyContent: 'center',
  flex: 1,
  minWidth: 0,
  height: '100%',
})

const WrapperSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  padding: theme.spacing.large,
  maxWidth: theme.breakpoints.desktopLarge,
  width: '100%',
  height: '100%',
  minHeight: 0,
  minWidth: 0,
  flex: 1,
}))
