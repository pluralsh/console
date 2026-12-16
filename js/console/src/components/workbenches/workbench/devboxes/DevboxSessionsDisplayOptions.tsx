import { Radio } from '@pluralsh/design-system'
import {
  ALL_DISPLAY_VIEWS,
  DisplayFilterSection,
  DisplayRadioGroup,
  DisplaySection,
  DisplaySortHeader,
  DisplayViewToggle,
} from 'components/utils/display/DisplayPanel'
import {
  ALL_SESSION_STAGES,
  DevboxSessionsDisplay,
  DevboxSessionsDisplayState,
  sessionCounts,
  visibleAgents,
} from './devboxSessionsDisplay'
import { agentLabel } from './devboxStartForm'
import { DevboxThreadNode, THREAD_STAGES } from './devboxThreads'

export function DevboxSessionsDisplayOptions({
  display: { state, onChange },
  tree,
  ended,
}: {
  display: DevboxSessionsDisplay
  tree: DevboxThreadNode[]
  // an ended instance's sessions have no status to filter by
  ended: boolean
}) {
  const counts = sessionCounts(tree)
  const agents = visibleAgents(tree)

  return (
    <>
      <DisplayViewToggle
        view={state.view}
        views={ALL_DISPLAY_VIEWS}
        onChange={(view) => onChange({ ...state, view })}
      />
      {!ended && (
        <DisplayFilterSection
          title="Status"
          options={ALL_SESSION_STAGES}
          selected={state.stages}
          counts={counts.stages}
          getLabel={(stage) =>
            THREAD_STAGES.find((s) => s.stage === stage)?.label ?? stage
          }
          onChange={(stages) => onChange({ ...state, stages })}
        />
      )}
      {agents.length > 0 && (
        <DisplayFilterSection
          title="Agent"
          options={agents}
          selected={state.agents}
          counts={counts.agents}
          getLabel={agentLabel}
          onChange={(selected) => onChange({ ...state, agents: selected })}
        />
      )}
      <DisplaySection>
        <DisplaySortHeader
          direction={state.direction}
          onChange={(direction) => onChange({ ...state, direction })}
        />
        <DisplayRadioGroup
          value={state.sort}
          onChange={(value) =>
            onChange({
              ...state,
              sort: value as DevboxSessionsDisplayState['sort'],
            })
          }
        >
          <Radio
            small
            value="activity"
          >
            Last updated
          </Radio>
          <Radio
            small
            value="title"
          >
            Title
          </Radio>
        </DisplayRadioGroup>
      </DisplaySection>
    </>
  )
}
