import {
  ArrowRightIcon,
  Button,
  CameraIcon,
  CaretLeftIcon,
  CaretRightIcon,
  ClockIcon,
  DownloadIcon,
  Flex,
  GitCompareIcon,
  ICON_FRAME_ICON_SIZE,
  IconFrame,
  InfoOutlineIcon,
  Input,
  PlusIcon,
  Modal,
  MoonIcon,
  PlayFilledIcon,
  StopIcon,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { GqlError } from 'components/utils/Alert'
import { Confirm } from 'components/utils/Confirm'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import {
  DevboxAgentType,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  useCancelDevboxInstanceMutation,
  useCancelDevboxKeepAwakeMutation,
  useCreateDevboxSnapshotMutation,
  useKeepDevboxInstanceAwakeMutation,
  useSuspendDevboxInstanceMutation,
} from 'generated/graphql'
import { useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { WORKBENCH_DEVBOX_THREAD_QUERY_PARAM } from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { TRUNCATE } from 'components/utils/truncate'
import {
  AGENT_PROVIDER,
  attachablePlans,
  billingSwitches,
  linkedAgentsFrom,
  PROVIDER_PLAN,
  useAgentCredentials,
  useSwitchBilling,
  useWorkbenchAllowsSubscriptions,
} from './devboxCredentials'
import { agentLabel, DevboxBilling } from './devboxStartForm'
import { DevboxAttachPlanModal } from './DevboxAttachPlanModal'
import { useDevboxChangeStat } from './devboxChanges'
import { useDevboxPanel } from './DevboxControlPanel'
import { DevboxCreatePrButton } from './DevboxCreatePrButton'
import { DevboxDiffStat, diffStatLabel } from './DevboxDiffStat'
import { useDevboxPullRequests } from './devboxPullRequests'
import { rootThread, selectedThread } from './devboxThreads'
import { isInstanceLive, isInstanceTerminal } from './devboxIdle'
import { useKeepAwakeActions } from './DevboxKeepAwakeMenu'
import { DevboxSlideMenu, MenuAction } from './DevboxSlideMenu'

const AWAKE_MENU_KEY = 'awake-menu'
const AWAKE_BACK_KEY = 'awake-back'
const BILLING_KEY = 'billing-'
const ATTACH_KEY = 'attach-plan-'

const billingSwitchLabel = (agent: DevboxAgentType, to: DevboxBilling) => {
  const provider = AGENT_PROVIDER[agent]
  return to === 'subscription' && provider
    ? `Run ${agentLabel(agent)} on my ${PROVIDER_PLAN[provider]}`
    : `Run ${agentLabel(agent)} on the Plural AI proxy`
}

const attachPlanLabel = (agent: DevboxAgentType) => {
  const provider = AGENT_PROVIDER[agent]
  return `Attach ${provider ? PROVIDER_PLAN[provider] : `${agentLabel(agent)} plan`}`
}

export function DevboxInstanceHeader({
  instance,
  overview,
  agent,
  maxDeferralSeconds,
  now,
  onResume,
  resuming,
  onImportSession,
  summaryOpen,
  onToggleSummary,
}: {
  instance: DevboxInstanceFragment
  /** the session list or board is showing: no session's changes or PR to act on */
  overview?: boolean
  /** the agent being worked with (the open thread's, or the new session's): its plan and switches are the ones shown */
  agent?: Nullable<DevboxAgentType>
  maxDeferralSeconds: number
  now: Date
  onResume: () => void
  resuming: boolean
  onImportSession?: () => void
  summaryOpen?: boolean
  onToggleSummary?: () => void
}) {
  const { popToast } = useSimpleToast()
  const [stopOpen, setStopOpen] = useState(false)
  const [snapshotOpen, setSnapshotOpen] = useState(false)
  const [switching, setSwitching] =
    useState<Nullable<{ agent: DevboxAgentType; to: DevboxBilling }>>(null)
  const [switchLoading, setSwitchLoading] = useState(false)
  const switchBilling = useSwitchBilling()
  const { me } = useLogin()
  const owner = !!me?.id && me.id === instance.user?.id
  const credentialsApi = useAgentCredentials()
  const { credentials } = credentialsApi
  const [attaching, setAttaching] = useState<Nullable<DevboxAgentType>>(null)
  const allowsSubscriptions = useWorkbenchAllowsSubscriptions(
    owner ? instance.workbench?.id : null
  )
  const live = isInstanceLive(instance.status)
  const terminal = isInstanceTerminal(instance.status)
  const suspended = instance.status === DevboxInstanceStatus.Suspended

  const onError = (e: Error) =>
    popToast({ content: e.message, severity: 'danger' })
  const [keepAwake, keepAwakeState] = useKeepDevboxInstanceAwakeMutation({
    onError,
  })
  const [cancelKeepAwake, cancelKeepAwakeState] =
    useCancelDevboxKeepAwakeMutation({ onError })
  const [suspend, suspendState] = useSuspendDevboxInstanceMutation({ onError })
  const [stop, stopState] = useCancelDevboxInstanceMutation({
    onCompleted: () => setStopOpen(false),
  })

  const forAgent = (a: Nullable<DevboxAgentType>) => !agent || a === agent
  const box = instance.devbox
  const keepAwakeActions = useKeepAwakeActions({
    keepAwakeUntil: instance.keepAwakeUntil,
    maxDeferralSeconds,
    now,
    onKeepAwake: (until) =>
      keepAwake({
        variables: { id: instance.id, until: until.toISOString() },
      }),
    onCancel: () => cancelKeepAwake({ variables: { id: instance.id } }),
  })

  const awakeActions: MenuAction[] = [
    ...keepAwakeActions.items,
    {
      key: AWAKE_BACK_KEY,
      label: 'Back',
      icon: <CaretLeftIcon size={ICON_FRAME_ICON_SIZE.small} />,
    },
  ]
  const switches =
    owner && live
      ? billingSwitches(
          instance,
          linkedAgentsFrom(credentials),
          allowsSubscriptions
        ).filter((sw) => forAgent(sw.agent))
      : []
  // the workbench allows a plan the owner hasn't linked yet: set it up from here rather than hunting for the profile
  const attachable =
    owner && live && !credentialsApi.loading
      ? attachablePlans(
          instance,
          linkedAgentsFrom(credentials),
          allowsSubscriptions
        ).filter(forAgent)
      : []
  const mainActions = (
    [
      ...switches.map(({ agent, to }) => ({
        key: `${BILLING_KEY}${agent}`,
        label: billingSwitchLabel(agent, to),
        icon: <ArrowRightIcon size={ICON_FRAME_ICON_SIZE.small} />,
      })),
      ...attachable.map((agent) => ({
        key: `${ATTACH_KEY}${agent}`,
        label: attachPlanLabel(agent),
        icon: <PlusIcon size={ICON_FRAME_ICON_SIZE.small} />,
      })),
      live && {
        key: AWAKE_MENU_KEY,
        label: 'Keep awake',
        icon: <ClockIcon size={ICON_FRAME_ICON_SIZE.small} />,
        right: <CaretRightIcon size={ICON_FRAME_ICON_SIZE.small} />,
      },
      live && {
        key: 'snapshot',
        // says why it's greyed out while one is being taken
        label:
          instance.status === DevboxInstanceStatus.Snapshotting
            ? 'Taking a snapshot…'
            : 'Take snapshot',
        icon: <CameraIcon size={ICON_FRAME_ICON_SIZE.small} />,
        disabled: instance.status === DevboxInstanceStatus.Snapshotting,
      },
      live &&
        onImportSession && {
          key: 'import',
          label: 'Import a session',
          icon: <DownloadIcon size={ICON_FRAME_ICON_SIZE.small} />,
        },
      live && {
        key: 'suspend',
        label: 'Suspend',
        icon: <MoonIcon size={ICON_FRAME_ICON_SIZE.small} />,
      },
      !terminal && {
        key: 'stop',
        label: 'Stop instance',
        icon: (
          <StopIcon
            size={ICON_FRAME_ICON_SIZE.small}
            color="icon-danger"
          />
        ),
        destructive: true,
      },
    ] as (MenuAction | false | undefined)[]
  ).filter((a): a is MenuAction => !!a)
  return (
    <Flex
      justify="space-between"
      align="center"
      gap="medium"
      css={{ minWidth: 0, container: `${HEADER_CONTAINER} / inline-size` }}
    >
      <TitleSC>
        <TitleNameSC>
          {box?.name && (
            <>
              <BoxNameSC>{box.name}</BoxNameSC>
              <TitleSlashSC>/</TitleSlashSC>
            </>
          )}
          <InstanceNameSC>
            {instance.name || instance.id.slice(0, 8)}
          </InstanceNameSC>
        </TitleNameSC>
        {onToggleSummary && (
          <IconFrame
            clickable
            size="small"
            type={summaryOpen ? 'secondary' : 'tertiary'}
            aria-label="About this instance"
            aria-expanded={!!summaryOpen}
            tooltip={summaryOpen ? 'Hide info' : 'About this instance'}
            icon={<InfoOutlineIcon />}
            onClick={onToggleSummary}
          />
        )}
      </TitleSC>
      <Flex
        gap="xsmall"
        align="center"
        css={{ flexShrink: 0 }}
      >
        {live && !overview && (
          <CollapsibleSC $below={360}>
            <ChangesButton instanceId={instance.id} />
          </CollapsibleSC>
        )}
        {live && !overview && (
          <CollapsibleSC $below={560}>
            <CreatePrButton instance={instance} />
          </CollapsibleSC>
        )}
        {/* only while it needs a manual resume: the switcher's icon shows a
            wake in flight. Secondary like its neighbours: the primary Resume
            sits with the suspended message in the main view */}
        {suspended && !resuming && (
          <Button
            small
            secondary
            startIcon={<PlayFilledIcon />}
            onClick={onResume}
          >
            Resume
          </Button>
        )}
        {!!mainActions.length && (
          <DevboxSlideMenu
            main={mainActions}
            sub={awakeActions}
            submenuKey={AWAKE_MENU_KEY}
            backKey={AWAKE_BACK_KEY}
            disabled={
              suspendState.loading ||
              keepAwakeState.loading ||
              cancelKeepAwakeState.loading
            }
            onSelect={(key) => {
              if (keepAwakeActions.onSelect(key)) return
              if (key === 'snapshot') setSnapshotOpen(true)
              if (key === 'import') onImportSession?.()
              if (key === 'suspend') suspend({ variables: { id: instance.id } })
              if (key === 'stop') setStopOpen(true)
              const sw = switches.find(
                (s) => `${BILLING_KEY}${s.agent}` === key
              )
              if (sw) setSwitching(sw)
              const attach = attachable.find(
                (agent) => `${ATTACH_KEY}${agent}` === key
              )
              if (attach) setAttaching(attach)
            }}
          />
        )}
      </Flex>
      <Confirm
        open={stopOpen}
        close={() => setStopOpen(false)}
        destructive
        label="Stop"
        title="Stop instance"
        text="Stopping ends the instance and discards anything not pushed or snapshotted. Transcripts stay archived."
        loading={stopState.loading}
        error={stopState.error}
        submit={() => stop({ variables: { id: instance.id } })}
      />
      <Confirm
        open={!!switching}
        close={() => setSwitching(null)}
        label="Switch"
        title={
          switching ? billingSwitchLabel(switching.agent, switching.to) : ''
        }
        text={`Switching restarts this instance's ${agentLabel(switching?.agent)} agent and resumes its open sessions. ${
          switching?.to === 'subscription'
            ? 'Its usage then counts against your plan instead of the workbench budget.'
            : 'Its usage then goes through the Plural AI proxy and counts against the workbench budget.'
        }`}
        loading={switchLoading}
        submit={() => {
          if (!switching) return
          setSwitchLoading(true)
          switchBilling(instance.id, switching.agent, switching.to)
            .then(() => setSwitching(null))
            .catch(onError)
            .then(() => setSwitchLoading(false))
        }}
      />
      <DevboxAttachPlanModal
        instanceId={instance.id}
        agent={attaching}
        api={credentialsApi}
        onClose={() => setAttaching(null)}
      />
      {keepAwakeActions.modal}
      {snapshotOpen && (
        <SnapshotModal
          instance={instance}
          onClose={() => setSnapshotOpen(false)}
        />
      )}
    </Flex>
  )
}

// the instance's outstanding changes, opening them in the panel
function ChangesButton({ instanceId }: { instanceId: string }) {
  const stat = useDevboxChangeStat(instanceId, true)
  const { setOpen, setTab } = useDevboxPanel()
  if (!stat.files) return null
  return (
    <Button
      small
      secondary
      startIcon={<GitCompareIcon />}
      aria-label={`View changes: ${diffStatLabel(stat)}`}
      onClick={() => {
        setTab('changes')
        setOpen(true)
      }}
    >
      <Flex
        gap="xsmall"
        align="center"
      >
        <span>
          {stat.files} {stat.files === 1 ? 'file' : 'files'}
        </span>
        <DevboxDiffStat stat={stat} />
      </Flex>
    </Button>
  )
}

// the pr is credited to the thread in view (a subagent's to the thread it
// works for), so its row shows the open-pr icon
export function CreatePrButton({
  instance,
}: {
  instance: DevboxInstanceFragment
}) {
  const [params] = useSearchParams()
  const { refetch } = useDevboxPullRequests(instance.id)
  const { setOpen, setTab, showPullRequest } = useDevboxPanel()
  const thread = rootThread(
    instance.threads,
    selectedThread(
      instance.threads,
      params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM)
    )
  )
  return (
    <DevboxCreatePrButton
      instanceId={instance.id}
      threadId={thread?.id}
      agentsRunning={(instance.runningThreads ?? 0) > 0}
      onCreated={(url) => {
        refetch()
        if (url) showPullRequest(url)
        else {
          setTab('prs')
          setOpen(true)
        }
      }}
    />
  )
}

const HEADER_CONTAINER = 'devbox-header'

// a button that's also in the side panel, so a narrow header leaves it out
// rather than cut the instance's name: creating a PR first, then the changes
const CollapsibleSC = styled.div<{ $below: number }>(({ $below }) => ({
  display: 'contents',
  [`@container ${HEADER_CONTAINER} (max-width: ${$below}px)`]: {
    display: 'none',
  },
}))

// the rest about the instance is in its info panel, so the names have room; the
// box's goes before the instance's own is cut
const TitleSC = styled.div(({ theme }) => ({
  containerType: 'inline-size',
  flex: 1,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  minWidth: 0,
}))

const TitleNameSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2Bold,
  display: 'flex',
  minWidth: 0,
  whiteSpace: 'nowrap',
  color: theme.colors.text,
}))

const InstanceNameSC = styled.span({ ...TRUNCATE, minWidth: 0 })

const BoxNameSC = styled.span(({ theme }) => ({
  ...TRUNCATE,
  '@container (max-width: 240px)': { display: 'none' },
  flexShrink: 100,
  minWidth: 0,
  color: theme.colors['text-light'],
}))

const TitleSlashSC = styled.span(({ theme }) => ({
  '@container (max-width: 240px)': { display: 'none' },
  margin: `0 ${theme.spacing.xsmall}`,
  color: theme.colors['text-xlight'],
}))

function SnapshotModal({
  instance,
  onClose,
}: {
  instance: DevboxInstanceFragment
  onClose: () => void
}) {
  const { popToast } = useSimpleToast()
  const [name, setName] = useState('')
  const [create, { loading, error }] = useCreateDevboxSnapshotMutation({
    onCompleted: () => {
      popToast({ content: 'Snapshot started', severity: 'success' })
      onClose()
    },
  })
  return (
    <Modal
      open
      onClose={onClose}
      header="Snapshot instance"
      actions={
        <Flex gap="small">
          <Button
            secondary
            onClick={onClose}
          >
            Cancel
          </Button>
          <Button
            loading={loading}
            onClick={() =>
              create({
                variables: {
                  instanceId: instance.id,
                  attributes: name.trim() ? { name: name.trim() } : undefined,
                },
              })
            }
          >
            Take snapshot
          </Button>
        </Flex>
      }
    >
      <Flex
        direction="column"
        gap="small"
      >
        {error && <GqlError error={error} />}
        <span>
          Captures the workspace so a new instance can pick up where this one
          left off. Agents keep running while it's taken.
        </span>
        <Input
          placeholder="Name (optional)"
          value={name}
          onChange={(e) => setName(e.currentTarget.value)}
        />
      </Flex>
    </Modal>
  )
}
