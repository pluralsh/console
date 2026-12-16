import { allSelected, DisplayView } from 'components/utils/display/DisplayPanel'
import {
  DevboxAgentType,
  DevboxThreadStage,
  SortDirection,
} from 'generated/graphql'
import { countBy, intersection, isEmpty, xor } from 'lodash'
import {
  WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM,
  WORKBENCH_DEVBOX_FILE_QUERY_PARAM,
  WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_PR_QUERY_PARAM,
  WORKBENCH_DEVBOX_TAB_QUERY_PARAM,
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
  WORKBENCH_DEVBOX_VIEW_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import { DevboxThreadNode, THREAD_STAGES, threadTitle } from './devboxThreads'

type SessionSort = 'activity' | 'title'

export type DevboxSessionsDisplayState = {
  view: DisplayView
  stages: DevboxThreadStage[]
  agents: DevboxAgentType[]
  sort: SessionSort
  direction: SortDirection
}

export type DevboxSessionsDisplay = {
  state: DevboxSessionsDisplayState
  onChange: (next: DevboxSessionsDisplayState) => void
}

export const ALL_SESSION_STAGES: DevboxThreadStage[] = THREAD_STAGES.map(
  ({ stage }) => stage
)
const ALL_AGENTS = Object.values(DevboxAgentType)

export const DEFAULT_SESSIONS_DISPLAY: DevboxSessionsDisplayState = {
  view: 'details',
  stages: ALL_SESSION_STAGES,
  agents: ALL_AGENTS,
  sort: 'activity',
  direction: SortDirection.Desc,
}

// these open something of a session's, so a link with one isn't to the overview
const SESSION_PARAMS = [
  WORKBENCH_DEVBOX_THREAD_QUERY_PARAM,
  WORKBENCH_DEVBOX_TAB_QUERY_PARAM,
  WORKBENCH_DEVBOX_VIEW_QUERY_PARAM,
  WORKBENCH_DEVBOX_FILE_QUERY_PARAM,
  WORKBENCH_DEVBOX_IMAGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_CHANGE_QUERY_PARAM,
  WORKBENCH_DEVBOX_PR_QUERY_PARAM,
]

// the view in the URL, else the session it links to, else the overview
export function toSessionsView(params: URLSearchParams): DisplayView {
  const view = params.get(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM)
  if (view === 'list' || view === 'board' || view === 'details') return view
  return SESSION_PARAMS.some((key) => params.has(key)) ? 'details' : 'list'
}

// the open session's URL already means Details, so only that goes unnamed
export function withSessionsView(prev: URLSearchParams, view: DisplayView) {
  const next = new URLSearchParams(prev)
  next.delete(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM)
  if (view !== 'details' || toSessionsView(next) !== 'details')
    next.set(WORKBENCH_DEVBOX_DISPLAY_QUERY_PARAM, view)
  return next
}

export const allStagesSelected = (stages: DevboxThreadStage[]) =>
  allSelected(stages, ALL_SESSION_STAGES)

export const sessionCounts = (tree: DevboxThreadNode[]) => ({
  stages: countBy(tree, 'stage') as Partial<Record<DevboxThreadStage, number>>,
  agents: countBy(tree, 'agent') as Partial<Record<DevboxAgentType, number>>,
})

// only agents with sessions here are worth offering
export const visibleAgents = (tree: DevboxThreadNode[]) =>
  ALL_AGENTS.filter((agent) => tree.some((t) => t.agent === agent))

// `ended`: an ended instance's sessions have no status to filter by
export const hasSessionFilters = (
  { stages, agents }: DevboxSessionsDisplayState,
  ended: boolean
) => (!ended && !allStagesSelected(stages)) || !allSelected(agents, ALL_AGENTS)

export const resetSessionFilters = (
  state: DevboxSessionsDisplayState
): DevboxSessionsDisplayState => ({
  ...state,
  stages: DEFAULT_SESSIONS_DISPLAY.stages,
  agents: DEFAULT_SESSIONS_DISPLAY.agents,
})

export function sessionFilterEmptyKind(
  { stages, agents }: DevboxSessionsDisplayState,
  tree: DevboxThreadNode[],
  ended: boolean
) {
  const visible = visibleAgents(tree)
  if (!ended && isEmpty(stages)) return 'statuses'
  if (!isEmpty(visible) && isEmpty(intersection(visible, agents)))
    return 'agents'
  return null
}

// as the alerts' severity chips: with every status selected a chip narrows to
// itself, and unselecting the last goes back to all
export function toggleStageChip(
  stages: DevboxThreadStage[],
  stage: DevboxThreadStage
): DevboxThreadStage[] {
  if (allStagesSelected(stages)) return [stage]
  const next = xor(stages, [stage])
  return isEmpty(next) ? ALL_SESSION_STAGES : next
}

// filters and orders sessions that come latest activity first
export function arrangeSessions(
  tree: DevboxThreadNode[],
  { stages, agents, sort, direction }: DevboxSessionsDisplayState,
  ended: boolean
): DevboxThreadNode[] {
  const shown = tree.filter(
    (t) =>
      (ended || !t.stage || stages.includes(t.stage)) &&
      (!t.agent || agents.includes(t.agent))
  )
  const asc = direction === SortDirection.Asc
  if (sort === 'activity') return asc ? shown.toReversed() : shown
  return shown.toSorted(
    (a, b) => (asc ? 1 : -1) * threadTitle(a).localeCompare(threadTitle(b))
  )
}
