// Mock devbox usage data (PROD-5483).
//
// The devbox usage metrics API does not exist yet, so this module generates a
// deterministic, seeded dataset that has the same shape the dashboard needs.
// Replace `getDevboxUsageModel` with a GraphQL query once the backend lands.

import { DevboxAgentType } from 'generated/graphql'
import type { UsageRangeOption } from '../common/workbenchUsage'

export const DEVBOX_DAYS = 60

export type DevboxAgent = {
  id: DevboxAgentType
  color: 'blue' | 'green' | 'purple' | 'yellow'
}

export type DevboxTeam = { id: string; label: string }

export type DevboxUser = { name: string; team: string }

export type DevboxCell = {
  day: number
  user: number
  agent: number
  team: string
  created: number
  merged: number
  tokens: number // millions
  cost: number // USD
  hours: number
  calls: number[]
}

export type DevboxUsageModel = {
  agents: DevboxAgent[]
  teams: DevboxTeam[]
  users: DevboxUser[]
  tools: string[]
  cells: DevboxCell[]
  endDate: Date
}

const AGENTS = [
  {
    id: DevboxAgentType.Claude,
    color: 'blue',
    rate: 0.47,
    tok: 3.1,
    cpm: 0.57,
  },
  {
    id: DevboxAgentType.Codex,
    color: 'green',
    rate: 0.36,
    tok: 3.15,
    cpm: 0.575,
  },
  {
    id: DevboxAgentType.Gemini,
    color: 'purple',
    rate: 0.33,
    tok: 3.9,
    cpm: 0.57,
  },
  {
    id: DevboxAgentType.Opencode,
    color: 'yellow',
    rate: 0.38,
    tok: 3.6,
    cpm: 0.57,
  },
] as const

const TEAMS: DevboxTeam[] = [
  { id: 'platform', label: 'Platform' },
  { id: 'sre', label: 'SRE' },
  { id: 'app', label: 'App Eng' },
]

const USERS = [
  {
    name: 'd.reyes',
    team: 'platform',
    base: 1.5,
    skill: 1.15,
    mix: [0.85, 0.1, 0, 0.05],
  },
  {
    name: 'm.weber',
    team: 'platform',
    base: 1.1,
    skill: 1.05,
    mix: [0.8, 0.2, 0, 0],
  },
  {
    name: 'a.patel',
    team: 'platform',
    base: 0.8,
    skill: 0.95,
    mix: [0.15, 0.85, 0, 0],
  },
  {
    name: 'l.moreau',
    team: 'platform',
    base: 0.5,
    skill: 1.0,
    mix: [0.2, 0, 0, 0.8],
  },
  { name: 'k.osei', team: 'sre', base: 1.3, skill: 1.1, mix: [0.1, 0.9, 0, 0] },
  { name: 's.tanaka', team: 'sre', base: 1.0, skill: 0.95, mix: [0, 0, 1, 0] },
  {
    name: 'r.haddad',
    team: 'sre',
    base: 0.7,
    skill: 1.0,
    mix: [0.4, 0, 0.6, 0],
  },
  { name: 'e.nilsson', team: 'sre', base: 0.6, skill: 1.05, mix: [1, 0, 0, 0] },
  {
    name: 'j.lindqvist',
    team: 'app',
    base: 0.9,
    skill: 1.0,
    mix: [0.9, 0, 0, 0.1],
  },
  { name: 't.brooks', team: 'app', base: 0.8, skill: 0.9, mix: [0, 1, 0, 0] },
  {
    name: 'n.ivanova',
    team: 'app',
    base: 0.7,
    skill: 1.0,
    mix: [0.6, 0, 0, 0.4],
  },
  {
    name: 'p.santos',
    team: 'app',
    base: 0.5,
    skill: 0.9,
    mix: [0.3, 0.7, 0, 0],
  },
]

const TOOLS = [
  'GitHub',
  'Kubernetes',
  'Prometheus',
  'Linear',
  'Elastic',
  'Slack',
  'AWS',
]
const TOOL_BASE = [52, 34, 16, 11, 8, 4, 3]
const TEAM_TOOL_MULT: Record<string, number[]> = {
  platform: [1, 1.4, 0.8, 1, 0.7, 1, 2],
  sre: [0.9, 1.5, 2, 0.8, 1.8, 1.3, 1],
  app: [1.2, 0.6, 0.5, 1.4, 0.6, 0.9, 0.6],
}

function mulberry32(seed: number) {
  let a = seed
  return () => {
    a |= 0
    a = (a + 0x6d2b79f5) | 0
    let t = Math.imul(a ^ (a >>> 15), 1 | a)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

let cached: DevboxUsageModel | undefined

export function getDevboxUsageModel(): DevboxUsageModel {
  if (cached) return cached

  const rng = mulberry32(42)
  const sround = (x: number) => {
    const f = Math.floor(x)
    return f + (rng() < x - f ? 1 : 0)
  }
  const endDate = new Date()
  endDate.setHours(0, 0, 0, 0)
  const cells: DevboxCell[] = []

  for (let day = 0; day < DEVBOX_DAYS; day++) {
    const date = new Date(endDate)
    date.setDate(endDate.getDate() - (DEVBOX_DAYS - 1 - day))
    const weekday = date.getDay()
    const dayFactor =
      (weekday === 0 || weekday === 6 ? 0.4 : 1) *
      (0.7 + (0.6 * day) / (DEVBOX_DAYS - 1))

    USERS.forEach((u, ui) => {
      AGENTS.forEach((a, ai) => {
        if (!u.mix[ai]) return
        const created = sround(u.base * u.mix[ai] * dayFactor * (0.5 + rng()))
        if (!created) return
        const merged = Math.min(
          created,
          sround(created * a.rate * u.skill * (0.6 + 0.8 * rng()))
        )
        const tokens = created * a.tok * (0.8 + 0.4 * rng())
        const calls = TOOL_BASE.map((b, ti) =>
          Math.round(
            created * b * TEAM_TOOL_MULT[u.team][ti] * (0.8 + 0.4 * rng())
          )
        )
        cells.push({
          day,
          user: ui,
          agent: ai,
          team: u.team,
          created,
          merged,
          tokens,
          cost: tokens * a.cpm,
          hours: merged * (0.6 + 0.35 * rng()),
          calls,
        })
      })
    })
  }

  cached = {
    agents: AGENTS.map(({ id, color }) => ({ id, color })),
    teams: TEAMS,
    users: USERS.map(({ name, team }) => ({ name, team })),
    tools: TOOLS,
    cells,
    endDate,
  }

  return cached
}

export type DevboxFilters = { team: string; agent: string }

export type DevboxTotals = {
  created: number
  merged: number
  tokens: number
  cost: number
  hours: number
  devboxes: number
  calls: number[]
}

export type DayWindow = [number, number]

export function rangeWindows(range: UsageRangeOption) {
  const last = DEVBOX_DAYS - 1
  const cur: DayWindow =
    range === '1D'
      ? [last, last]
      : range === '1W'
        ? [last - 6, last]
        : [last - 29, last]
  const len = cur[1] - cur[0] + 1

  return { cur, prev: [cur[0] - len, cur[0] - 1] as DayWindow }
}

export function cellMatches(
  model: DevboxUsageModel,
  cell: DevboxCell,
  [from, to]: DayWindow,
  { team, agent }: Partial<DevboxFilters>
) {
  if (cell.day < from || cell.day > to) return false
  if (team && team !== 'all' && cell.team !== team) return false
  if (agent && agent !== 'all' && model.agents[cell.agent].id !== agent)
    return false
  return true
}

export function sumCells(
  model: DevboxUsageModel,
  window: DayWindow,
  filters: Partial<DevboxFilters>
): DevboxTotals {
  const totals: DevboxTotals = {
    created: 0,
    merged: 0,
    tokens: 0,
    cost: 0,
    hours: 0,
    devboxes: 0,
    calls: model.tools.map(() => 0),
  }
  const boxes = new Set<string>()

  for (const cell of model.cells) {
    if (!cellMatches(model, cell, window, filters)) continue
    totals.created += cell.created
    totals.merged += cell.merged
    totals.tokens += cell.tokens
    totals.cost += cell.cost
    totals.hours += cell.hours
    boxes.add(`${cell.user}:${cell.agent}`)
    cell.calls.forEach((v, i) => {
      totals.calls[i] += v
    })
  }
  totals.devboxes = boxes.size

  return totals
}

export function dayDate(model: DevboxUsageModel, day: number) {
  const date = new Date(model.endDate)
  date.setDate(model.endDate.getDate() - (DEVBOX_DAYS - 1 - day))
  return date
}
