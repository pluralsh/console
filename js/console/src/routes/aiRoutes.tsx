import { AIAgentRun } from 'components/ai/agent-runs/details/AIAgentRun.tsx'
import { InfraResearch } from 'components/ai/infra-research/details/InfraResearch.tsx'
import { InfraResearches } from 'components/ai/infra-research/InfraResearches.tsx'
import { Navigate, Route, useParams } from 'react-router-dom'
import {
  AI_ABS_PATH,
  AI_AGENT_RUNS_ABS_PATH,
  AI_AGENT_RUNS_PARAM_RUN_ID,
  AI_INFRA_RESEARCH_ABS_PATH,
  AI_INFRA_RESEARCH_PARAM_ID,
} from './aiRoutesConsts'
import { getPodDetailsRoutes } from './cdRoutes.tsx'
import { SENTINELS_ABS_PATH } from './cdRoutesConsts.tsx'
import { WORKBENCHES_ABS_PATH } from './workbenchesRoutesConsts.tsx'

// sentinels moved to cd: keep old links (pipeline gates, chat chips, bookmarks) working
function SentinelsRedirect() {
  const rest = useParams()['*']

  return (
    <Navigate
      replace
      to={rest ? `${SENTINELS_ABS_PATH}/${rest}` : SENTINELS_ABS_PATH}
    />
  )
}

// the plural ai page is gone: agent runs are started from workbenches, and sentinels live in cd
export const aiRoutes = [
  <Route
    path={AI_ABS_PATH}
    element={
      <Navigate
        replace
        to={WORKBENCHES_ABS_PATH}
      />
    }
  />,
  <Route
    path={AI_AGENT_RUNS_ABS_PATH}
    element={
      <Navigate
        replace
        to={WORKBENCHES_ABS_PATH}
      />
    }
  />,
  <Route
    path={`${AI_ABS_PATH}/threads`}
    element={
      <Navigate
        replace
        to={WORKBENCHES_ABS_PATH}
      />
    }
  />,
  <Route
    path={`${AI_ABS_PATH}/sentinels/*`}
    element={<SentinelsRedirect />}
  />,
  <Route
    path={AI_INFRA_RESEARCH_ABS_PATH}
    element={<InfraResearches />}
  />,
  <Route
    path={`${AI_INFRA_RESEARCH_ABS_PATH}/:${AI_INFRA_RESEARCH_PARAM_ID}`}
    element={<InfraResearch />}
  />,
  <Route
    path={`${AI_AGENT_RUNS_ABS_PATH}/:${AI_AGENT_RUNS_PARAM_RUN_ID}`}
    element={<AIAgentRun />}
  />,
  getPodDetailsRoutes('agent-run'),
]
