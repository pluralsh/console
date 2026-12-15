import { Button, Callout, Flex } from '@pluralsh/design-system'
import { DevboxInstanceFragment, DevboxInstanceStatus } from 'generated/graphql'
import { useEffect, useState } from 'react'
import { HYDRATION_REASON_ID } from './devboxIdle'
import { DevboxNewSession, NEW_SESSION_MAX_WIDTH } from './DevboxNewSession'

// dev only: add ?launchPreview to the new instance page and Launch instance
// plays a made-up launch instead of starting a real instance
export const LAUNCH_PREVIEW_QUERY_PARAM = 'launchPreview'

export const isLaunchPreview = (params: URLSearchParams) =>
  import.meta.env.DEV && params.has(LAUNCH_PREVIEW_QUERY_PARAM)

const REPOS = 5

type Step = { at: number; status: DevboxInstanceStatus; detail?: string }

const WORKTREES = 3

// a step every `gap` ms from `at`, counting `n` items of a setup step
const counted = (at: number, gap: number, n: number, step: string) =>
  Array.from({ length: n + 1 }, (_, i) => ({
    at: at + i * gap,
    status: DevboxInstanceStatus.Running,
    detail: `${step} ${i}/${n}`,
  }))

const CLONE_AT = 8_000
const READ_AT = CLONE_AT + (REPOS + 1) * 1_800
const WORKTREES_AT = READ_AT + (REPOS + 1) * 500
const READY_AT = WORKTREES_AT + (WORKTREES + 1) * 1_200

// roughly the pace of a real first boot, sped up; details are worded as the
// box reports them
const STEPS: Step[] = [
  { at: 0, status: DevboxInstanceStatus.Pending },
  { at: 2_500, status: DevboxInstanceStatus.Provisioning },
  ...counted(CLONE_AT, 1_800, REPOS, 'cloning repositories'),
  ...counted(READ_AT, 500, REPOS, 'reading repositories'),
  ...counted(WORKTREES_AT, 1_200, WORKTREES, 'preparing worktrees'),
  { at: READY_AT, status: DevboxInstanceStatus.Running },
]

// the real new session screen, fed a stand-in instance that walks through a
// launch, so the agent, model and autonomy pickers are the workbench's own
export function DevboxLaunchPreview({
  name,
  devbox,
  onBack,
}: {
  name: string
  devbox: DevboxInstanceFragment['devbox']
  onBack: () => void
}) {
  const [run, setRun] = useState(0)
  const [elapsed, setElapsed] = useState(0)
  const [sent, setSent] = useState<Nullable<string>>(null)

  useEffect(() => {
    const startedAt = Date.now()
    const timer = setInterval(() => setElapsed(Date.now() - startedAt), 250)
    return () => clearInterval(timer)
  }, [run])

  const step = STEPS.findLast((s) => s.at <= elapsed) ?? STEPS[0]
  const instance = {
    __typename: 'DevboxInstance',
    id: `launch-preview-${run}`,
    name,
    status: step.status,
    devbox,
    idleState: step.detail
      ? {
          busyReasons: [
            { terminal_id: HYDRATION_REASON_ID, detail: step.detail },
          ],
        }
      : null,
  } as DevboxInstanceFragment

  return (
    <Flex
      direction="column"
      gap="medium"
      width="100%"
      maxWidth={NEW_SESSION_MAX_WIDTH}
      height="100%"
      margin="0 auto"
    >
      {sent ? (
        <Callout
          severity="success"
          title="Session started"
        >
          The app now opens the new session, already working on: {sent}
        </Callout>
      ) : (
        <DevboxNewSession
          // a fresh screen per run, so the launch starts over
          key={run}
          instance={instance}
          onStarted={() => {}}
          simulateSend={setSent}
        />
      )}
      <Flex
        gap="small"
        justify="flex-end"
      >
        <Button
          small
          tertiary
          onClick={onBack}
        >
          Back to form
        </Button>
        <Button
          small
          secondary
          onClick={() => {
            setElapsed(0)
            setSent(null)
            setRun((r) => r + 1)
          }}
        >
          Replay
        </Button>
      </Flex>
    </Flex>
  )
}
