import {
  ArrowTopRightIcon,
  Button,
  CheckOutlineIcon,
  CheckRoundedIcon,
  CircleDashIcon,
  Chip,
  Codeline,
  Flex,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import usePersistedState from 'components/hooks/usePersistedState'
import { GqlError, GqlErrorType } from 'components/utils/Alert'
import { GenerateAccessToken } from 'components/utils/GenerateAccessToken'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { SidebarBtnSC } from 'components/workbenches/workbench/create-edit/WorkbenchCreateOrEdit'
import { useMeQuery, useScmConnectionQuery } from 'generated/graphql'
import { ReactNode, Suspense, useState, useSyncExternalStore } from 'react'
import styled from 'styled-components'
import { GitHubSetupStep } from './steps/scm-setup/GitHubSetupStep'
import { PLURAL_SCM_CONNECTION } from './steps/scm-setup/ManualGitSetup'
import { WebhookSetupStep } from './steps/scm-setup/WebhookSetupStep'

const HOW_TO_USE_DOCS_URL = 'https://docs.plural.sh/getting-started/how-to-use'
// same walkthrough video as the Plural Cloud setup guide panel
const SETUP_VIDEO_EMBED_URL =
  'https://www.youtube-nocookie.com/embed/sEb_gflm-ME?rel=0'

// Dev-only: `VITE_PREVIEW_CLOUD_SETUP=true yarn start` shows setup as a fresh
// Plural Cloud instance would see it, against any backend. It never applies to
// production builds.
const PREVIEW_CLOUD_SETUP =
  import.meta.env.DEV && import.meta.env.VITE_PREVIEW_CLOUD_SETUP === 'true'

export function useCloudSetupState() {
  const { configuration } = useLogin()
  const [markedConnected, setMarkedConnected] = useCloudConnectedFlag()
  const isCloud = PREVIEW_CLOUD_SETUP || !!configuration?.cloud
  const installed = !PREVIEW_CLOUD_SETUP && !!configuration?.installed

  // The login query only refreshes every few minutes; poll faster until the
  // management cluster checks in so the step completes on its own.
  useMeQuery({
    pollInterval: 15 * 1000,
    skip: !isCloud || installed || markedConnected,
  })

  return {
    isCloud,
    cloudConnected: installed || markedConnected,
    markCloudConnected: () => setMarkedConnected(true),
  }
}

// Flags read by several mounted components (Home, the checklist, ...) live in a shared store rather than
// per-hook state, so setting one updates them all.
function createSharedFlag(key: string) {
  const listeners = new Set<() => void>()
  let preview = false
  const read = () =>
    PREVIEW_CLOUD_SETUP ? preview : localStorage.getItem(key) === 'true'

  return function useSharedFlag(): [boolean, (value: boolean) => void] {
    const value = useSyncExternalStore((cb) => {
      listeners.add(cb)
      return () => listeners.delete(cb)
    }, read)

    return [
      value,
      (next) => {
        if (PREVIEW_CLOUD_SETUP) preview = next
        else localStorage.setItem(key, String(next))
        listeners.forEach((cb) => cb())
      },
    ]
  }
}

// "I've connected my cloud"
const useCloudConnectedFlag = createSharedFlag(
  'plural-cloud-setup-cloud-connected'
)
// set from creating the source control connection here until its webhook is made or skipped
export const useWebhookPendingFlag = createSharedFlag(
  'plural-cloud-setup-webhook-pending'
)

// in preview mode, keep flags in memory so a reload resets them
export function useCloudSetupFlag(key: string, defaultValue = false) {
  const persisted = usePersistedState(key, defaultValue)
  const inMemory = useState(defaultValue)
  return PREVIEW_CLOUD_SETUP ? inMemory : persisted
}

export enum SetupStepKey {
  ConnectCloud = 'connect-cloud',
  SourceControl = 'source-control',
  Webhook = 'webhook',
  Learn = 'learn',
}

export type SetupStep = { key: SetupStepKey; label: string; done: boolean }

// Step state for the Home setup card. Steps complete themselves from backend state; "Learn" is
// optional reading, so opening it counts as done.
//
// The webhook step is only outstanding after this card creates the source control connection, until a webhook is
// made or skipped. A connection made any other way (say the GitHub App this card used to install, which brings its
// own webhook) never asks for one.
export function useCloudSetupSteps() {
  const { isCloud, cloudConnected, markCloudConnected } = useCloudSetupState()
  const [learnDone, setLearnDone] = useCloudSetupFlag('cloud-setup-learn-done')
  const [webhookPending, setWebhookPending] = useWebhookPendingFlag()
  const [dismissed, setDismissed] = useCloudSetupFlag('cloud-setup-dismissed')

  const { data: scmData } = useScmConnectionQuery({
    variables: { name: PLURAL_SCM_CONNECTION },
    fetchPolicy: 'cache-and-network',
  })
  const scmConnected = !!scmData?.scmConnection
  const webhookDone = scmConnected && !webhookPending

  const steps: SetupStep[] = [
    {
      key: SetupStepKey.ConnectCloud,
      label: 'Connect your cloud',
      done: cloudConnected,
    },
    {
      key: SetupStepKey.SourceControl,
      label: 'Connect source control',
      done: scmConnected,
    },
    {
      key: SetupStepKey.Webhook,
      label: 'Listen for repository updates',
      done: webhookDone,
    },
    {
      key: SetupStepKey.Learn,
      label: 'Learn how to use Plural',
      done: learnDone,
    },
  ]

  const [activeStep, setActiveStep] = useState<SetupStepKey>(
    steps.find((s) => !s.done)?.key ?? SetupStepKey.ConnectCloud
  )

  const selectStep = (key: SetupStepKey) => {
    setActiveStep(key)
    if (key === SetupStepKey.Learn) setLearnDone(true)
  }

  return {
    isCloud,
    cloudConnected,
    scmConnected,
    webhookDone,
    steps,
    activeStep,
    selectStep,
    markCloudConnected,
    // connecting source control moves straight on to its webhook
    onScmCreated: () => {
      setWebhookPending(true)
      setActiveStep(SetupStepKey.Webhook)
    },
    onWebhookDone: () => setWebhookPending(false),
    dismissed,
    // dismissing the card also ends a pending webhook step: with the card gone there'd be nothing left to
    // finish it, and Home would keep showing the setup view for it
    dismiss: () => {
      setDismissed(true)
      setWebhookPending(false)
    },
  }
}

// Same sidebar item as the workbench create/edit flow: label on the left,
// status icon on the right.
export function CloudSetupStepNav({
  steps,
  activeStep,
  onSelect,
}: {
  steps: SetupStep[]
  activeStep: SetupStepKey
  onSelect: (key: SetupStepKey) => void
}) {
  return (
    <>
      {steps.map((step) => (
        <SidebarBtnSC
          key={step.key}
          $active={activeStep === step.key}
          aria-current={activeStep === step.key ? 'step' : undefined}
          onClick={() => onSelect(step.key)}
          endIcon={
            step.done ? (
              <CheckOutlineIcon
                color="icon-success"
                size={16}
              />
            ) : (
              <CircleDashIcon
                color="icon-light"
                size={16}
              />
            )
          }
        >
          {step.label}
        </SidebarBtnSC>
      ))}
    </>
  )
}

export function CloudSetupStepContent({
  activeStep,
  cloudConnected,
  scmConnected,
  webhookDone,
  onCloudConnected,
  onScmCreated,
  onWebhookDone,
  onSelectStep,
  showVideo = true,
}: {
  activeStep: SetupStepKey
  cloudConnected: boolean
  scmConnected: boolean
  webhookDone: boolean
  onCloudConnected?: () => void
  onScmCreated: () => void
  onWebhookDone: () => void
  onSelectStep: (key: SetupStepKey) => void
  // set false where a guide panel already shows the video
  showVideo?: boolean
}) {
  return (
    <StepContentSC>
      {activeStep === SetupStepKey.ConnectCloud && (
        <ConnectCloudPanel
          done={cloudConnected}
          onConnected={onCloudConnected}
        />
      )}
      {activeStep === SetupStepKey.SourceControl && (
        <SourceControlPanel
          done={scmConnected}
          onCreated={onScmCreated}
        />
      )}
      {activeStep === SetupStepKey.Webhook && (
        <WebhookPanel
          done={webhookDone}
          onDone={onWebhookDone}
          onConnectScm={() => onSelectStep(SetupStepKey.SourceControl)}
        />
      )}
      {activeStep === SetupStepKey.Learn && (
        <LearnPanel showVideo={showVideo} />
      )}
    </StepContentSC>
  )
}

export function SetupVideo() {
  return (
    <VideoSC>
      <iframe
        src={SETUP_VIDEO_EMBED_URL}
        title="Getting started with Plural Cloud"
        allow="accelerometer; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
        allowFullScreen
        loading="lazy"
      />
    </VideoSC>
  )
}

function PanelIntro({
  chip,
  description,
}: {
  chip: ReactNode
  description: string
}) {
  return (
    <Flex
      direction="column"
      gap="medium"
      align="flex-start"
    >
      {chip}
      <p className="description">{description}</p>
    </Flex>
  )
}

function DoneChip({ children }: { children: ReactNode }) {
  return (
    <Chip
      severity="success"
      icon={<CheckRoundedIcon />}
    >
      {children}
    </Chip>
  )
}

function ConnectCloudPanel({
  done,
  onConnected,
}: {
  done: boolean
  onConnected?: () => void
}) {
  const [error, setError] = useState<GqlErrorType | undefined>(undefined)

  if (done)
    return (
      <PanelIntro
        chip={<DoneChip>Connected</DoneChip>}
        description="Your management cluster is connected and reporting in. You're ready to start deploying."
      />
    )

  return (
    <>
      <PanelIntro
        chip={<Chip severity="warning">Required · about 10 min</Chip>}
        description="Generate an access token, then run the Plural CLI on your machine. This creates your management cluster."
      />
      {error && <GqlError error={error} />}
      <SubStepSC>
        <h3>1. Generate an access token</h3>
        <GenerateAccessToken setError={setError} />
      </SubStepSC>
      <SubStepSC>
        <h3>2. Run this and paste the token when asked</h3>
        <Codeline displayText="$ plural up --cloud">plural up --cloud</Codeline>
        <p className="hint">
          No CLI yet? Run <code>brew install pluralsh/plural/plural</code>. This
          step checks itself off when your cluster checks in.
        </p>
      </SubStepSC>
      {onConnected && (
        <div>
          <Button
            secondary
            onClick={onConnected}
          >
            I've connected to my cloud
          </Button>
        </div>
      )}
    </>
  )
}

function SourceControlPanel({
  done,
  onCreated,
}: {
  done: boolean
  onCreated: () => void
}) {
  if (done)
    return (
      <PanelIntro
        chip={<DoneChip>Connected</DoneChip>}
        description="Plural can open pull requests in your repositories. You can change this any time in SCM connection settings."
      />
    )

  return (
    <>
      <PanelIntro
        chip={<Chip severity="neutral">Optional</Chip>}
        description="Connect GitHub so Plural can open pull requests in your repositories."
      />
      <Suspense fallback={<LoadingIndicator />}>
        <GitHubSetupStep onCreated={onCreated} />
      </Suspense>
    </>
  )
}

function WebhookPanel({
  done,
  onDone,
  onConnectScm,
}: {
  done: boolean
  onDone: () => void
  onConnectScm: () => void
}) {
  if (done)
    return (
      <PanelIntro
        chip={<DoneChip>Done</DoneChip>}
        description="You can add or manage webhooks any time in SCM webhook settings."
      />
    )

  return (
    <>
      <PanelIntro
        chip={<Chip severity="neutral">Optional</Chip>}
        description="A webhook tells Plural about pushes and pull requests in your repositories, so it can react to them as they happen."
      />
      <Suspense fallback={<LoadingIndicator />}>
        <WebhookSetupStep
          onDone={onDone}
          onConnectScm={onConnectScm}
        />
      </Suspense>
    </>
  )
}

function LearnPanel({ showVideo }: { showVideo: boolean }) {
  return (
    <>
      <PanelIntro
        chip={<Chip severity="neutral">Optional · about 5 min</Chip>}
        description={
          showVideo
            ? 'A short tour of the core concepts: clusters, services, pipelines and how Plural keeps them in sync. Watch the walkthrough, then dig into the "How to use Plural" guide.'
            : 'A short tour of the core concepts: clusters, services, pipelines and how Plural keeps them in sync. The walkthrough video is in the setup guide, and the "How to use Plural" guide goes deeper.'
        }
      />
      {showVideo && <SetupVideo />}
      <div>
        <Button
          secondary
          as="a"
          href={HOW_TO_USE_DOCS_URL}
          target="_blank"
          rel="noreferrer"
          endIcon={<ArrowTopRightIcon />}
        >
          Open docs
        </Button>
      </div>
    </>
  )
}

const StepContentSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.large,
  minWidth: 0,
  '.description': {
    ...theme.partials.text.body1,
    color: theme.colors.text,
    margin: 0,
  },
}))

// matches the video frame in Plural Cloud's setup guide panel
const VideoSC = styled.div(({ theme }) => ({
  flexShrink: 0,
  aspectRatio: '16 / 9',
  width: '100%',
  maxWidth: 640,
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.default,
  overflow: 'clip',
  backgroundColor: theme.colors['fill-zero'],
  iframe: { display: 'block', width: '100%', height: '100%', border: 'none' },
}))

const SubStepSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  h3: {
    ...theme.partials.text.body1Bold,
    color: theme.colors.text,
    margin: 0,
  },
  '.hint': {
    ...theme.partials.text.body2,
    color: theme.colors['text-light'],
    margin: 0,
  },
  code: {
    ...theme.partials.text.code,
    padding: `1px ${theme.spacing.xxsmall}`,
    borderRadius: theme.borderRadiuses.medium,
    border: theme.borders['fill-two'],
    backgroundColor: theme.colors['fill-two'],
  },
}))
