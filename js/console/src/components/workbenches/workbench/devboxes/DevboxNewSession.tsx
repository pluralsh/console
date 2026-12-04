import { ListBoxItem } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { CaptionP } from 'components/utils/typography/Text'
import {
  DevboxAgentType,
  DevboxInstanceFragment,
  DevboxInstanceStatus,
  DevboxProbeStatus,
} from 'generated/graphql'
import { useEffect, useRef, useState } from 'react'
import styled from 'styled-components'
import {
  autonomyChoices,
  defaultAutonomy,
  isAutonomyOption,
} from './devboxAutonomy'
import {
  DevboxAgentIcon,
  DevboxAgentLabel,
  DevboxModelLabel,
  DevboxModelProviderIcon,
} from './DevboxChips'
import { DevboxComposer, persistComposerDraft } from './DevboxComposer'
import { DevboxLaunching } from './DevboxLaunchCard'
import { launchStage } from './devboxLaunch'
import {
  hydrationProgress,
  isInstanceLive,
  isInstanceTerminal,
} from './devboxIdle'
import { AutonomyPillSelect, PillSelect } from './DevboxPromptPills'
import {
  agentLabel,
  agentsOf,
  defaultAgentOf,
  defaultModelOf,
  findAgent,
  instanceBilling,
  isProxyBilled,
  modelDisplayName,
  modelDisplayNameOf,
  modelsOf,
} from './devboxStartForm'
import { useDevboxWorkspaceApi } from './devboxWorkspaceApi'
import { useStartDevboxThread } from './useStartDevboxThread'

export function DevboxNewSession({
  instance,
  onStarted,
  simulateSend,
}: {
  instance: DevboxInstanceFragment
  onStarted: (threadId: string) => void
  // dev preview only: takes the prompt instead of starting a real session
  simulateSend?: (text: string) => void
}) {
  const box = instance.devbox
  const agents = agentsOf(box)
  // the model and autonomy reset with the agent, as both are per agent
  const [picks, setPicks] = useState<{
    agent: Nullable<DevboxAgentType>
    model?: Nullable<string>
    autonomy?: Nullable<string>
  }>(() => ({ agent: instance.agent ?? defaultAgentOf(box)?.type ?? null }))
  const { agent } = picks
  const agentEntry = findAgent(box, agent)
  const billing = instanceBilling(instance, agent)
  const models = modelsOf(agentEntry, billing)
  const autonomyOption = (agentEntry?.configOptions ?? []).find(
    isAutonomyOption
  )
  const proxyBilled = isProxyBilled(instance, agent)
  const autonomyLevels = autonomyOption
    ? autonomyChoices(autonomyOption, box?.autonomy, proxyBilled)
    : []

  const model =
    picks.model !== undefined
      ? picks.model
      : defaultModelOf(agentEntry, billing)
  const autonomy =
    picks.autonomy !== undefined
      ? picks.autonomy
      : autonomyOption
        ? defaultAutonomy(autonomyOption, box?.autonomy, proxyBilled)
        : null

  const { start, error } = useStartDevboxThread(instance)
  const live = isInstanceLive(instance.status)
  const terminal = isInstanceTerminal(instance.status)
  const hydrating = live ? hydrationProgress(instance.idleState) : null
  // a suspended box is waiting to be resumed, not launching
  const launching =
    instance.status === DevboxInstanceStatus.Pending ||
    instance.status === DevboxInstanceStatus.Provisioning ||
    (live && !!hydrating)
  const ready = live && !hydrating
  const justLaunched = useJustLaunched(launching, ready)
  const name = instance.name ?? instance.devbox?.name ?? 'your devbox'
  const { listFiles, searchFiles } = useDevboxWorkspaceApi(
    live && !simulateSend ? instance.id : null
  )

  const send = (text: string, files: File[]) =>
    simulateSend
      ? (simulateSend(text), true)
      : agent
        ? start({
            agent,
            model,
            configOptions: autonomyOption
              ? { [autonomyOption.configId]: autonomy }
              : {},
            text,
            files,
          }).then(
            (id) => {
              if (id) onStarted(id)
              return !!id
            },
            () => false
          )
        : false

  // a first prompt sent while the box launches, started once it's ready
  const [queued, setQueued] = useState<Nullable<QueuedPrompt>>(null)
  // remounting the composer is how a cancelled prompt goes back into it
  const [composerKey, setComposerKey] = useState(0)
  const draftKey = `new:${instance.id}`
  const cancelQueued = () => {
    if (queued) persistComposerDraft(draftKey, queued)
    setQueued(null)
    setComposerKey((k) => k + 1)
  }
  const sendingQueued = useRef(false)
  // the latest picks, so the queued prompt runs with the agent shown now
  const sendRef = useRef(send)
  useEffect(() => {
    sendRef.current = send
  })
  useEffect(() => {
    if (!ready || !queued || sendingQueued.current) return
    sendingQueued.current = true
    void Promise.resolve(sendRef.current(queued.text, queued.files)).finally(
      () => {
        sendingQueued.current = false
        setQueued(null)
      }
    )
  }, [ready, queued])

  return (
    <CenterSC>
      {error && <GqlError error={error} />}
      {terminal ? (
        <CaptionP $color="text-xlight">
          This instance has ended. Start a new instance to keep working.
        </CaptionP>
      ) : (
        <>
          {(launching || justLaunched) && (
            <DevboxLaunching
              name={name}
              stage={launchStage(instance.status, hydrating)}
              ready={!launching}
              readyHint={`Give ${agentLabel(agent)} its first task below`}
              queued={queued?.text}
              onCancelQueued={cancelQueued}
            />
          )}
          <DevboxComposer
            key={composerKey}
            draftKey={draftKey}
            insertsFor={instance.id}
            commands={agentEntry?.commands}
            listFiles={listFiles}
            searchFiles={searchFiles}
            autoFocus
            disabled={!agent || !!queued || (!ready && !launching)}
            placeholder={
              queued
                ? `Your first task starts when ${name} is ready`
                : launching
                  ? `Give ${agentLabel(agent)} a first task now; it starts when ${name} is ready`
                  : live
                    ? `Tell ${agentLabel(agent)} what to do, / for commands or @ for files`
                    : 'You can start a session once the instance is running'
            }
            onSubmit={(text, files) => {
              if (ready) return send(text, files)
              if (!text.trim() && !files.length) return false
              setQueued({ text, files })
              return true
            }}
            toolbar={
              <>
                {!!agents.length && (
                  <PillSelect
                    label="Agent"
                    selectedKey={agent}
                    onSelect={(key) =>
                      setPicks({ agent: key as DevboxAgentType })
                    }
                    showArrow={agents.length > 1}
                    disabled={agents.length < 2}
                    title={
                      agents.length < 2
                        ? `${agentLabel(agent)}, the only one this box offers`
                        : undefined
                    }
                    trigger={<DevboxAgentLabel agent={agent} />}
                  >
                    {agents.map((a) => (
                      <ListBoxItem
                        key={a.type}
                        label={agentLabel(a.type)}
                        leftContent={<DevboxAgentIcon agent={a.type} />}
                        disabled={unavailable(a.probeStatus)}
                        description={
                          unavailable(a.probeStatus)
                            ? "Not installed in the box's image"
                            : undefined
                        }
                      />
                    ))}
                  </PillSelect>
                )}
                {!!models.length && (
                  <PillSelect
                    label="Model"
                    selectedKey={model}
                    onSelect={(key) => setPicks({ ...picks, model: key })}
                    trigger={
                      <DevboxModelLabel
                        model={model}
                        label={modelDisplayNameOf(agentEntry, model) ?? 'Model'}
                      />
                    }
                  >
                    {models.map((m) => (
                      <ListBoxItem
                        key={m.id}
                        label={modelDisplayName(m)}
                        description={m.description ?? undefined}
                        leftContent={<DevboxModelProviderIcon model={m.id} />}
                      />
                    ))}
                  </PillSelect>
                )}
                {autonomyOption && !!autonomyLevels.length && (
                  <AutonomyPillSelect
                    levels={autonomyLevels}
                    value={autonomy}
                    onSelect={(key) => setPicks({ ...picks, autonomy: key })}
                  />
                )}
              </>
            }
          />
        </>
      )}
    </CenterSC>
  )
}

type QueuedPrompt = { text: string; files: File[] }

// whether this page watched the instance launch and it has since come up
function useJustLaunched(launching: boolean, ready: boolean) {
  const [sawLaunch, setSawLaunch] = useState(launching)
  if (launching && !sawLaunch) setSawLaunch(true)
  return sawLaunch && ready
}

// between the launch form's column and the old composer width
export const NEW_SESSION_MAX_WIDTH = 640

const unavailable = (status: Nullable<DevboxProbeStatus>) =>
  status === DevboxProbeStatus.Missing

const CenterSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'center',
  gap: theme.spacing.medium,
  width: '100%',
  maxWidth: NEW_SESSION_MAX_WIDTH,
  height: '100%',
  margin: '0 auto',
}))
