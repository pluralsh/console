import { Button, Callout, Flex, ReloadIcon } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import {
  Delta,
  DevboxAgentType,
  DevboxInstanceStatus,
  useDevboxInstanceIndexDeltaSubscription,
  useDevboxInstanceQuery,
  useDevboxInstanceStatusDeltaSubscription,
  useDevboxThreadDeltaSubscription,
  useResumeDevboxInstanceMutation,
  useWorkbenchDevboxesQuery,
} from 'generated/graphql'
import {
  DevboxInstanceIndexDeltaDocument,
  DevboxInstanceStatusDeltaDocument,
  DevboxThreadDeltaDocument,
} from 'generated/graphql-documents'
import { useEffect, useRef, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import {
  WORKBENCH_DEVBOX_POSITION_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { WorkbenchEmptyState } from '../../common/WorkbenchEmptyState'
import { DevboxBrowserView } from './DevboxBrowserTab'
import { DevboxPanelRail, useDevboxPanel } from './DevboxControlPanel'
import { isClusterOfflineError } from './devboxErrors'
import { useDevboxPullRequests } from './devboxPullRequests'
import { mergePendingInteractions } from './devboxInteractions'
import { mergeNewThreads } from './devboxThreadsCache'
import { writeDevboxRows } from './devboxRowOrder'
import { DevboxChangesViewer } from './DevboxChangesViewer'
import { DevboxFileViewer } from './DevboxFileViewer'
import { DevboxInstanceSummary } from './DevboxInstanceSummary'
import { DevboxCrashNotice } from './DevboxCrashNotice'
import {
  effectiveMaxDeferral,
  hydrationProgress,
  isInstanceLive,
} from './devboxIdle'
import { DevboxInstanceHeader } from './DevboxInstanceHeader'
import { DevboxNewSession } from './DevboxNewSession'
import { DEVBOX_HEADER_HEIGHT, InstanceSwitcher } from './DevboxSessionsSidebar'
import { DevboxThreadPane } from './DevboxThreadPane'
import {
  DevboxThreadSwitchIndicator,
  useBeginDevboxThreadSwitch,
} from './DevboxThreadSwitch'
import { DevboxSessionsDisplay } from './devboxSessionsDisplay'
import { DevboxSessionsOverview } from './DevboxSessionsOverview'
import { ImportThreadModal } from './DevboxThreadList'
import { selectedThread } from './devboxThreads'
import { useSubscriptionRecovery } from 'components/hooks/useSubscriptionRecovery'
import { useDevboxPresence } from './useDevboxPresence'
import { DevboxTimelineStoreApi } from './useDevboxTimeline'
import { useResumeOnOpen } from './useResumeOnOpen'
import { useDevboxWorkspaceApi } from './devboxWorkspaceApi'
import { addToPrompt } from './devboxPromptInserts'

export function DevboxInstanceView({
  instanceId,
  timeline,
  display,
  onOpenSession,
}: {
  instanceId: string
  timeline: DevboxTimelineStoreApi
  display: DevboxSessionsDisplay
  // a session was opened from the list or board
  onOpenSession?: () => void
}) {
  const [params, setParams] = useSearchParams()
  const { popToast } = useSimpleToast()
  const threadParam = params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
  const positionParam = params.get(WORKBENCH_DEVBOX_POSITION_QUERY_PARAM)
  const position = positionParam ? Number(positionParam) : null
  const [importOpen, setImportOpen] = useState(false)
  const [summaryOpen, setSummaryOpen] = useState(false)
  const [newSessionAgent, setNewSessionAgent] =
    useState<Nullable<DevboxAgentType>>(null)

  const query = useDevboxInstanceQuery({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'cache-and-network',
  })
  const { data, loading, error, refetch } = query
  const instance = data?.devboxInstance
  const workbenchId = instance?.workbench?.id ?? ''

  const { data: workbenchData } = useWorkbenchDevboxesQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
  })
  const { refetch: refetchPullRequests } = useDevboxPullRequests(instanceId, {
    poll: true,
  })

  // live deltas can arrive out of order, so their rows are written by
  // writeDevboxRows, which keeps the cache's newer values (see devboxRowOrder)
  const statusDeltas = useDevboxInstanceStatusDeltaSubscription({
    variables: { id: instanceId },
    skip: !instanceId,
    fetchPolicy: 'no-cache',
    onData: ({ client: { cache }, data: { data } }) => {
      writeDevboxRows(
        cache,
        DevboxInstanceStatusDeltaDocument,
        ['devboxInstanceStatusDelta', 'payload'],
        'DevboxInstance',
        [data?.devboxInstanceStatusDelta?.payload]
      )
    },
  })
  const threadDeltas = useDevboxThreadDeltaSubscription({
    variables: { instanceId },
    skip: !instanceId,
    fetchPolicy: 'no-cache',
    onData: ({ client: { cache }, data: { data } }) => {
      writeDevboxRows(
        cache,
        DevboxThreadDeltaDocument,
        ['devboxThreadDelta', 'payload'],
        'DevboxThread',
        [data?.devboxThreadDelta?.payload]
      )
      const delta = data?.devboxThreadDelta?.delta
      if (delta && delta !== Delta.Update) refetch()
    },
  })

  // approvals and questions the agent is blocked on arrive here, not as thread
  // deltas, as do the threads and subagents the agent starts itself
  const indexRevision = useRef(-1)
  const indexDeltas = useDevboxInstanceIndexDeltaSubscription({
    variables: { instanceId },
    skip: !instanceId,
    fetchPolicy: 'no-cache',
    onData: ({ client: { cache }, data: { data } }) => {
      const payload = data?.devboxInstanceIndexDelta?.payload
      if (!payload) return
      const path = ['devboxInstanceIndexDelta', 'payload']
      const threads = writeDevboxRows(
        cache,
        DevboxInstanceIndexDeltaDocument,
        [...path, 'threads'],
        'DevboxThread',
        payload.threads
      )
      const interactions = writeDevboxRows(
        cache,
        DevboxInstanceIndexDeltaDocument,
        [...path, 'interactions'],
        'DevboxInteraction',
        payload.interactions
      )
      // the aggregate is ordered by its revision, which only moves forward
      const revision = Number(payload.revision ?? NaN)
      const foregroundState = payload.foregroundState
      if (
        foregroundState &&
        Number.isFinite(revision) &&
        revision >= indexRevision.current
      ) {
        indexRevision.current = revision
        cache.modify({
          id: cache.identify({
            __typename: 'DevboxInstance',
            id: instanceId,
          }),
          fields: { foregroundState: () => foregroundState },
        })
      }
      // a stale interaction mustn't take a newer one off (or back onto) the
      // pending list; a stale thread is still a thread the list needs
      mergePendingInteractions(cache, instanceId, interactions.current)
      mergeNewThreads(cache, instanceId, [...threads.current, ...threads.stale])
    },
  })

  // each delta subscription missed updates while it was down, so a recovery
  // refetches the instance (the timeline store reloads its own sessions)
  const recovery = { skip: !instanceId, onRecover: refetch }
  const deltasDown = [
    useSubscriptionRecovery(statusDeltas, recovery),
    useSubscriptionRecovery(threadDeltas, recovery),
    useSubscriptionRecovery(indexDeltas, recovery),
  ].some(Boolean)

  const live = isInstanceLive(instance?.status)
  const {
    viewedFile,
    selectFile,
    change,
    selectChange,
    openFile,
    browserInMain,
    browserToPanel,
  } = useDevboxPanel()
  const api = useDevboxWorkspaceApi(instanceId)
  const [resume, resumeState] = useResumeDevboxInstanceMutation({
    onError: (e) => popToast({ content: e.message, severity: 'danger' }),
  })
  const suspended = instance?.status === DevboxInstanceStatus.Suspended
  const overview = display.state.view !== 'details'
  // browsing the sessions leaves a suspended box asleep: a ping would wake it
  useDevboxPresence(
    instanceId,
    overview && suspended ? undefined : instance?.status
  )
  useResumeOnOpen({
    instanceId,
    open: !overview,
    status: loading ? undefined : instance?.status,
    resume: () => resume({ variables: { id: instanceId } }),
  })
  const resuming = resumeState.loading || (!!resumeState.data && suspended)
  useStatusFallback(query, {
    // workspace setup reports progress in bursts, and its last report is what
    // ends the launch screen, so it's polled for too in case a delta is lost
    settling:
      resuming ||
      instance?.status === DevboxInstanceStatus.Pending ||
      instance?.status === DevboxInstanceStatus.Provisioning ||
      (live && !!hydrationProgress(instance?.idleState)),
    live,
  })

  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const timer = setInterval(() => setNow(new Date()), 1000)
    return () => clearInterval(timer)
  }, [])

  // surface live-only notices once
  const { dispatch: timelineDispatch } = timeline
  const liveNotices = timeline.store.notices
  useEffect(() => {
    for (const notice of liveNotices) {
      const message =
        (notice.payload.message as string) ??
        (notice.payload.text as string) ??
        'The agent sent a notice'
      popToast({ content: message, severity: 'info' })
      timelineDispatch({ type: 'dismissNotice', key: notice.key })
    }
  }, [liveNotices, popToast, timelineDispatch])

  // a pull request an agent opened mid-turn arrives as a live delta
  const announcedPrs = timeline.store.pullRequests.length
  useEffect(() => {
    if (announcedPrs) refetchPullRequests()
  }, [announcedPrs, refetchPullRequests])

  // replaces: a thread just started or imported takes the place of the new-session view, which back shouldn't
  // return to
  const setParam = (key: string, value: Nullable<string>) =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev)
        if (value) next.set(key, value)
        else next.delete(key)
        if (key === WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
          next.delete(WORKBENCH_DEVBOX_POSITION_QUERY_PARAM)
        return next
      },
      { replace: true }
    )
  const beginSwitch = useBeginDevboxThreadSwitch()
  const selectThread = (id: string) => {
    beginSwitch(id)
    setParam(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM, id)
  }

  if (!instance) {
    if (loading)
      return (
        <Flex
          padding="large"
          width="100%"
        >
          <RectangleSkeleton
            $height={480}
            $width="100%"
          />
        </Flex>
      )
    // a full-width callout at the top, like other workbench pages' load errors
    return error && !error.message.includes('could not find') ? (
      <Flex
        direction="column"
        padding="large"
        width="100%"
      >
        <GqlError
          header="Failed to load instance"
          error={error}
        />
      </Flex>
    ) : (
      <WorkbenchEmptyState
        message="Instance not found"
        description="It may have been deleted, or the link is out of date."
      />
    )
  }

  const selected = selectedThread(instance.threads, threadParam)
  // the agent being worked with: the open thread's, or the one picked for a new session
  const currentAgent = selected ? selected.agent : newSessionAgent
  const maxDeferral = effectiveMaxDeferral(
    instance.devbox?.idlePolicy?.maxDeferral,
    workbenchData?.workbench?.configuration?.devbox?.maxDeferral
  )
  const disconnected =
    deltasDown || timeline.subscriptionDown || isClusterOfflineError(error)

  const notices = (
    <>
      {disconnected && (
        <Callout
          severity="warning"
          title={
            isClusterOfflineError(error)
              ? "The box's cluster is offline"
              : 'Live updates disconnected'
          }
        >
          <Flex
            gap="small"
            align="center"
          >
            <span>
              Showing the last known state. Reconnect to catch up on anything
              missed.
            </span>
            <Button
              small
              secondary
              startIcon={<ReloadIcon />}
              onClick={() => {
                for (const deltas of [statusDeltas, threadDeltas, indexDeltas])
                  deltas.restart()
                timeline.restartSubscription()
                refetch()
                timeline.reload()
              }}
            >
              Reconnect
            </Button>
          </Flex>
        </Callout>
      )}
      {instance.statusReason &&
        instance.status === DevboxInstanceStatus.Failed && (
          <Callout
            severity="danger"
            title="Instance failed"
          >
            {instance.statusReason}
          </Callout>
        )}
    </>
  )

  return (
    <ViewSC>
      <MainSC>
        <HeaderBarSC>
          <DevboxInstanceHeader
            instance={instance}
            overview={overview}
            agent={currentAgent}
            maxDeferralSeconds={maxDeferral}
            now={now}
            resuming={resuming}
            onResume={() => resume({ variables: { id: instance.id } })}
            onImportSession={() => setImportOpen(true)}
            summaryOpen={summaryOpen}
            onToggleSummary={() => setSummaryOpen((open) => !open)}
          />
        </HeaderBarSC>
        {summaryOpen && (
          <DevboxInstanceSummary
            instance={instance}
            agent={currentAgent}
            now={now}
            onClose={() => setSummaryOpen(false)}
          />
        )}
        <DevboxCrashNotice
          key={instance.id}
          instance={instance}
        />
        {overview ? (
          <>
            <NoticesSC>{notices}</NoticesSC>
            <DevboxSessionsOverview
              instance={instance}
              timeline={timeline.store}
              display={display}
              onOpen={onOpenSession}
              switcher={
                <InstanceSwitcher
                  bare
                  workbenchId={workbenchId}
                  instanceId={instanceId}
                />
              }
            />
          </>
        ) : live && browserInMain && instance.devbox?.browser ? (
          <DevboxBrowserView
            instanceId={instanceId}
            api={api}
            live={live}
            placement="main"
            onMove={browserToPanel}
            onPick={(element) => {
              // back beside the conversation, where the prompt takes the element
              addToPrompt(instance.id, element)
              browserToPanel()
            }}
          />
        ) : live && change ? (
          <DevboxChangesViewer
            instanceId={instanceId}
            change={change}
            onOpenFile={openFile}
            onClose={() => selectChange(null)}
          />
        ) : live && viewedFile ? (
          <DevboxFileViewer
            key={viewedFile}
            api={api}
            path={viewedFile}
            onClose={() => selectFile(null)}
          />
        ) : (
          <BodySC>
            {notices}
            <ConversationSC>
              <DevboxThreadSwitchIndicator />
              {selected ? (
                <DevboxThreadPane
                  key={selected.id}
                  instance={instance}
                  thread={selected}
                  timeline={timeline}
                  position={selected.id === threadParam ? position : null}
                />
              ) : (
                <DevboxNewSession
                  instance={instance}
                  onStarted={selectThread}
                  onAgentChange={setNewSessionAgent}
                />
              )}
            </ConversationSC>
          </BodySC>
        )}
      </MainSC>
      {!overview && <DevboxPanelRail instance={instance} />}
      {importOpen && (
        <ImportThreadModal
          instance={instance}
          onClose={() => setImportOpen(false)}
          onImported={selectThread}
        />
      )}
    </ViewSC>
  )
}

const SETTLING_POLL_INTERVAL = 5_000

// Status reaches the page by subscription, which only starts after the first
// fetch, so a box that came up in between would look like it's starting forever.
// Polls while the status should be changing, and refetches the full instance
// (agents, billing, threads) once it's live, as status deltas carry only part of it.
function useStatusFallback(
  {
    refetch,
    startPolling,
    stopPolling,
  }: Pick<
    ReturnType<typeof useDevboxInstanceQuery>,
    'refetch' | 'startPolling' | 'stopPolling'
  >,
  { settling, live }: { settling: boolean; live: boolean }
) {
  useEffect(() => {
    if (!settling) return
    startPolling(SETTLING_POLL_INTERVAL)
    return () => stopPolling()
  }, [settling, startPolling, stopPolling])

  const wasLive = useRef(live)
  useEffect(() => {
    if (live && !wasLive.current) refetch()
    wasLive.current = live
  }, [live, refetch])
}

const ViewSC = styled.div({
  display: 'flex',
  flex: 1,
  height: '100%',
  minHeight: 0,
  minWidth: 0,
})

const MainSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minWidth: 0,
  minHeight: 0,
})

const HeaderBarSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'center',
  flexShrink: 0,
  boxSizing: 'border-box',
  height: DEVBOX_HEADER_HEIGHT,
  padding: `0 ${theme.spacing.large}`,
  backgroundColor: theme.colors['fill-accent'],
  borderBottom: theme.borders.hairline,
}))

const BodySC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  gap: theme.spacing.medium,
  // no top padding: the transcript pads its own scroll content, so text scrolls
  // up to the header instead of being cut off short of it
  padding: `0 ${theme.spacing.large} ${theme.spacing.large}`,
  '& > :first-child:not(:last-child)': { marginTop: theme.spacing.large },
}))

const NoticesSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  padding: `${theme.spacing.large} ${theme.spacing.large} 0`,
  '&:empty': { display: 'none' },
}))

const ConversationSC = styled.div({
  position: 'relative',
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  width: '100%',
  maxWidth: 960,
  margin: '0 auto',
})
