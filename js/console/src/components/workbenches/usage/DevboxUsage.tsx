import {
  AppIcon,
  ArrowUpIcon,
  Button,
  Chip,
  ProgressBar,
  Table,
} from '@pluralsh/design-system'
import { CaptionP } from 'components/utils/typography/Text'
import { createColumnHelper } from '@tanstack/react-table'
import { ReactNode, useEffect, useMemo, useState } from 'react'
import { DefaultTheme, useTheme } from 'styled-components'
import { DevboxAgentType } from 'generated/graphql'
import { WorkbenchGraphCard } from '../common/WorkbenchGraphCard'
import { WorkbenchStatCard } from '../common/WorkbenchStatCard'
import type { UsageRangeOption } from '../common/workbenchUsage'
import {
  DevboxAgentIcon,
  DevboxAgentLabel,
} from '../workbench/devboxes/DevboxChips'
import { agentLabel } from '../workbench/devboxes/devboxStartForm'
import {
  DevboxFilters,
  DevboxUsageModel,
  cellMatches,
  dayDate,
  getDevboxUsageModel,
  rangeWindows,
  sumCells,
} from './devboxUsageMock'
import { UsageChartCard, UsageFilterMenu, UsageMeterList } from './UsageUi'
import { downloadCsv } from './usageCsv'

const MONTHS = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
]

export const fmtDay = (d: Date) => `${MONTHS[d.getMonth()]} ${d.getDate()}`
const fmtTok = (m: number) =>
  m >= 1000
    ? `${(m / 1000).toFixed(2)}B`
    : `${m >= 10 ? Math.round(m) : m.toFixed(1)}M`
const fmtCost = (c: number) =>
  `$${c >= 100 ? Math.round(c).toLocaleString('en-US') : c.toFixed(2)}`
const fmtHrs = (h: number) => `${h >= 100 ? Math.round(h) : h.toFixed(1)}h`
const pct = (a: number, b: number) =>
  b ? `${Math.round((a / b) * 100)}%` : '—'

export function agentColor(theme: DefaultTheme, color: string) {
  switch (color) {
    case 'green':
      return theme.colors['graph-green']
    case 'purple':
      return theme.colors['graph-lilac']
    case 'yellow':
      return theme.colors['graph-red']
    default:
      return theme.colors['graph-blue']
  }
}

/* ---------- Filters (rendered in the shared filter row) ---------- */

export function useDevboxFilters() {
  const [filters, setFilters] = useState<DevboxFilters>({
    team: 'all',
    agent: 'all',
  })
  return { filters, setFilters }
}

export function DevboxFilterControls({
  filters,
  setFilters,
}: {
  filters: DevboxFilters
  setFilters: (f: DevboxFilters) => void
}) {
  const model = getDevboxUsageModel()
  const anyFilter = filters.team !== 'all' || filters.agent !== 'all'

  return (
    <>
      <UsageFilterMenu
        label="Team"
        width={200}
        selectedKey={filters.team}
        onChange={(team) => setFilters({ ...filters, team })}
        options={[
          { key: 'all', label: 'All teams' },
          ...model.teams.map((t) => ({ key: t.id, label: t.label })),
        ]}
      />
      <UsageFilterMenu
        label="Agent"
        selectedKey={filters.agent}
        onChange={(agent) => setFilters({ ...filters, agent })}
        options={[
          { key: 'all', label: 'All agents' },
          ...model.agents.map((a) => ({
            key: a.id,
            label: agentLabel(a.id),
            leftContent: <DevboxAgentIcon agent={a.id} />,
          })),
        ]}
      />
      {anyFilter && (
        <Button
          tertiary
          small
          onClick={() => setFilters({ team: 'all', agent: 'all' })}
        >
          Clear filters
        </Button>
      )}
    </>
  )
}

export function devboxScopeParts(filters: DevboxFilters) {
  const model = getDevboxUsageModel()
  const parts: string[] = []
  if (filters.team !== 'all')
    parts.push(model.teams.find((t) => t.id === filters.team)?.label ?? '')
  if (filters.agent !== 'all')
    parts.push(agentLabel(filters.agent as DevboxAgentType))
  return parts
}

/* ---------- View ---------- */

export function DevboxUsage({
  range,
  filters,
  setExporter,
}: {
  range: UsageRangeOption
  filters: DevboxFilters
  setExporter: (fn: (() => void) | undefined) => void
}) {
  const theme = useTheme()
  const model = getDevboxUsageModel()
  const [topN, setTopN] = useState(5)
  const data = useMemo(
    () => deriveDevboxUsage(model, range, filters, topN, theme),
    [model, range, filters, topN, theme]
  )
  useEffect(() => {
    setExporter(() =>
      downloadCsv(
        `devbox-usage-${range}.csv`,
        [
          'agent',
          'devboxes',
          'prs_created',
          'merged',
          'merge_rate',
          'tokens_m',
          'est_cost_usd',
        ],
        data.agentRows.map((a) => [
          agentLabel(a.name),
          a.devboxes,
          a.created,
          a.merged,
          a.rate == null ? '' : a.rate.toFixed(3),
          a.tokens.toFixed(2),
          a.cost.toFixed(2),
        ])
      )
    )
    return () => setExporter(undefined)
  }, [data, range, setExporter])

  return (
    <div
      css={{
        display: 'flex',
        flexDirection: 'column',
        gap: theme.spacing.large,
      }}
    >
      {/* KPIs: same cards as the Workbench usage view */}
      <div
        css={{
          display: 'grid',
          gap: theme.spacing.large,
          gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
        }}
      >
        {data.kpis.map((k) => (
          <WorkbenchStatCard
            key={k.label}
            label={k.label}
            value={k.value}
            helper={<KpiDelta kpi={k} />}
          />
        ))}
      </div>

      {/* Over-time charts: same layout as "Token & cost usage" */}
      <WorkbenchGraphCard
        title="PR velocity & time saved"
        hint={`PRs opened and merged by devbox agents per ${range === '1D' ? 'hour' : 'day'}, and cumulative hours saved.`}
        minContentHeight={0}
      >
        <div
          css={{
            display: 'grid',
            gap: theme.spacing.large,
            gridTemplateColumns: 'repeat(auto-fit, minmax(300px, 1fr))',
          }}
        >
          <UsageChartCard
            title="PRs created"
            value={data.cur.created}
            ariaLabel={`PRs created per ${range === '1D' ? 'hour' : 'day'}, ${data.rangeText}.`}
            formatValue={(v) => (range === '1D' ? v.toFixed(1) : `${v}`)}
            series={[
              {
                id: 'PRs created',
                color: theme.colors['graph-blue'],
                data: data.created,
              },
            ]}
          />
          <UsageChartCard
            title="PRs merged"
            value={data.cur.merged}
            ariaLabel={`PRs merged per ${range === '1D' ? 'hour' : 'day'}, ${data.rangeText}.`}
            formatValue={(v) => (range === '1D' ? v.toFixed(1) : `${v}`)}
            series={[
              {
                id: 'PRs merged',
                color: theme.colors['graph-lilac'],
                data: data.merged,
              },
            ]}
          />
          <UsageChartCard
            title="Hours saved"
            value={fmtHrs(data.cur.hours)}
            ariaLabel={`Cumulative hours saved, ${data.rangeText}, reaching ${fmtHrs(data.cur.hours)}.`}
            formatValue={fmtHrs}
            series={[
              {
                id: 'Hours saved',
                color: theme.colors['graph-green'],
                data: data.hours,
              },
            ]}
          />
        </div>
      </WorkbenchGraphCard>

      {/* By agent variant */}
      <WorkbenchGraphCard
        title="By agent variant"
        hint={
          filters.agent === 'all'
            ? 'Compare output and cost across the coding agents running in devboxes.'
            : 'Always compares every agent. The agent filter highlights its row.'
        }
        minContentHeight={0}
      >
        <Table
          fillLevel={1}
          data={data.agentRows}
          columns={agentColumns}
          highlightedRowId={filters.agent === 'all' ? undefined : filters.agent}
          reactTableOptions={{ getRowId: (row: AgentRow) => row.name }}
        />
      </WorkbenchGraphCard>

      {/* Users + integrations */}
      <div
        css={{ display: 'flex', flexWrap: 'wrap', gap: theme.spacing.large }}
      >
        <div css={{ flex: '3 1 560px', minWidth: 0, display: 'grid' }}>
          <WorkbenchGraphCard
            title="Top users"
            hint={`Ranked by PRs created. ${data.activeUsers} ${data.activeUsers === 1 ? 'person' : 'people'} used devboxes in this range.`}
            minContentHeight={0}
            rightContent={
              <UsageFilterMenu
                width={140}
                placement="right"
                selectedKey={`${topN}`}
                onChange={(k) => setTopN(Number(k))}
                options={[5, 10].map((n) => ({
                  key: `${n}`,
                  label: `Top ${n}`,
                }))}
              />
            }
          >
            <Table
              fillLevel={1}
              data={data.userRows}
              columns={userColumns}
              emptyStateProps={{
                message: 'No devbox activity for these filters in this range.',
              }}
            />
          </WorkbenchGraphCard>
        </div>

        <div css={{ flex: '2 1 360px', minWidth: 0, display: 'grid' }}>
          <WorkbenchGraphCard
            title="Tool calls by integration"
            hint={
              <CaptionP $color="text-input-disabled">
                Total calls&nbsp;
                <span css={{ color: theme.colors['text-light'] }}>
                  {data.toolTotal.toLocaleString('en-US')}
                </span>
              </CaptionP>
            }
            minContentHeight={0}
          >
            <UsageMeterList
              rows={data.toolRows.map((t, i) => ({
                key: t.name,
                label: t.name,
                value: `${t.calls.toLocaleString('en-US')} · ${t.share}`,
                share: t.barShare,
                color: TOOL_COLORS[i % TOOL_COLORS.length](theme),
              }))}
            />
          </WorkbenchGraphCard>
        </div>
      </div>
    </div>
  )
}

const TOOL_COLORS = [
  (t: DefaultTheme) => t.colors['graph-blue'],
  (t: DefaultTheme) => t.colors['graph-lilac'],
  (t: DefaultTheme) => t.colors['graph-green'],
  (t: DefaultTheme) => t.colors['graph-red'],
]

function KpiDelta({
  kpi,
}: {
  kpi: { delta: string; good: boolean; caption: string }
}) {
  const theme = useTheme()
  const up = kpi.delta.startsWith('+')
  const down = kpi.delta.startsWith('−')
  const color = kpi.good
    ? theme.colors['text-success-light']
    : theme.colors['text-danger-light']

  return (
    <span
      css={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: theme.spacing.xsmall,
      }}
    >
      {(up || down) && (
        <ArrowUpIcon
          size={10}
          color={color}
          css={down ? { transform: 'rotate(180deg)' } : undefined}
        />
      )}
      <span>
        <span css={{ color }}>{kpi.delta.replace(/^[+−]/, '')}</span>{' '}
        {kpi.caption}
      </span>
    </span>
  )
}

/* ---------- Tables ---------- */

type AgentRow = {
  name: DevboxAgentType
  color: string
  selected: boolean
  devboxes: number
  created: number
  merged: number
  rate: number | null
  tokens: number
  cost: number
}

type UserRow = {
  name: string
  initials: string
  team: string
  agent: DevboxAgentType
  prs: number
  merged: number
  tokens: number
  hours: number
}

function Num({ children, muted }: { children: ReactNode; muted?: boolean }) {
  const theme = useTheme()
  return (
    <span
      css={{
        display: 'block',
        width: '100%',
        textAlign: 'right',
        color: muted ? theme.colors['text-light'] : theme.colors.text,
      }}
    >
      {children}
    </span>
  )
}

const RightHeader = ({ children }: { children: ReactNode }) => (
  <span css={{ display: 'block', width: '100%', textAlign: 'right' }}>
    {children}
  </span>
)

const agentHelper = createColumnHelper<AgentRow>()
const agentColumns = [
  agentHelper.accessor('name', {
    id: 'agent',
    header: 'Agent',
    cell: ({ row: { original: a } }) => (
      <span css={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
        <DevboxAgentLabel agent={a.name} />
        {a.selected && (
          <Chip
            size="small"
            severity="neutral"
          >
            Filtered
          </Chip>
        )}
      </span>
    ),
  }),
  agentHelper.accessor('devboxes', {
    id: 'devboxes',
    header: () => <RightHeader>Devboxes</RightHeader>,
    cell: ({ getValue }) => <Num muted>{getValue()}</Num>,
  }),
  agentHelper.accessor('created', {
    id: 'created',
    header: () => <RightHeader>PRs created</RightHeader>,
    cell: ({ getValue }) => <Num>{getValue()}</Num>,
  }),
  agentHelper.accessor('merged', {
    id: 'merged',
    header: () => <RightHeader>Merged</RightHeader>,
    cell: ({ getValue }) => <Num>{getValue()}</Num>,
  }),
  agentHelper.accessor('rate', {
    id: 'rate',
    header: 'Merge rate',
    meta: { gridTemplate: '200px' },
    cell: ({ row: { original: a } }) => (
      <span
        css={{
          display: 'flex',
          alignItems: 'center',
          gap: 12,
          width: '100%',
        }}
      >
        <ProgressBar
          css={{ flex: '1 1 auto', marginTop: 0 }}
          height={6}
          mode="determinate"
          progress={a.rate ?? 0}
          progressColor={a.color}
          completeColor={a.color}
        />
        <span css={{ width: 40, textAlign: 'right' }}>
          {a.rate == null ? '—' : `${Math.round(a.rate * 100)}%`}
        </span>
      </span>
    ),
  }),
  agentHelper.accessor('tokens', {
    id: 'tokens',
    header: () => <RightHeader>Tokens</RightHeader>,
    cell: ({ getValue }) => <Num muted>{fmtTok(getValue())}</Num>,
  }),
  agentHelper.accessor('cost', {
    id: 'cost',
    header: () => <RightHeader>Est. cost</RightHeader>,
    cell: ({ getValue }) => <Num muted>{fmtCost(getValue())}</Num>,
  }),
  agentHelper.display({
    id: 'cpm',
    header: () => <RightHeader>Cost / merged PR</RightHeader>,
    cell: ({ row: { original: a } }) => (
      <Num>{a.merged ? fmtCost(a.cost / a.merged) : '—'}</Num>
    ),
  }),
]

const userHelper = createColumnHelper<UserRow>()
const userColumns = [
  userHelper.accessor('name', {
    id: 'user',
    header: 'User',
    cell: ({ row: { original: u } }) => <UserCell user={u} />,
  }),
  userHelper.accessor('team', {
    id: 'team',
    header: 'Team',
    cell: ({ getValue }) => <MutedText>{getValue()}</MutedText>,
  }),
  userHelper.accessor('agent', {
    id: 'agent',
    header: 'Main agent',
    cell: ({ row: { original: u } }) => (
      <MutedText>
        <span css={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
          <DevboxAgentLabel agent={u.agent} />
        </span>
      </MutedText>
    ),
  }),
  userHelper.accessor('prs', {
    id: 'prs',
    header: () => <RightHeader>PRs</RightHeader>,
    cell: ({ getValue }) => <Num>{getValue()}</Num>,
  }),
  userHelper.display({
    id: 'rate',
    header: () => <RightHeader>Merge rate</RightHeader>,
    cell: ({ row: { original: u } }) => <Num>{pct(u.merged, u.prs)}</Num>,
  }),
  userHelper.accessor('tokens', {
    id: 'tokens',
    header: () => <RightHeader>Tokens</RightHeader>,
    cell: ({ getValue }) => <Num muted>{fmtTok(getValue())}</Num>,
  }),
  userHelper.accessor('hours', {
    id: 'hours',
    header: () => <RightHeader>Hours saved</RightHeader>,
    cell: ({ getValue }) => <Num>{fmtHrs(getValue())}</Num>,
  }),
]

function MutedText({ children }: { children: ReactNode }) {
  const theme = useTheme()
  return <span css={{ color: theme.colors['text-light'] }}>{children}</span>
}

function UserCell({ user }: { user: UserRow }) {
  return (
    <span css={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}>
      <AppIcon
        size="xxxsmall"
        rounded
        initials={user.initials}
      />
      {user.name}
    </span>
  )
}

/* ---------- Derivation ---------- */

function delta(a: number, b: number, goodUp: boolean) {
  if (!b) return a ? { text: 'new', good: goodUp } : { text: '—', good: true }
  const d = (a - b) / b
  return {
    text: `${d >= 0 ? '+' : '−'}${Math.abs(Math.round(d * 100))}%`,
    good: goodUp ? d >= 0 : d <= 0,
  }
}

export function deriveDevboxUsage(
  model: DevboxUsageModel,
  range: UsageRangeOption,
  filters: DevboxFilters,
  topN: number,
  theme: DefaultTheme
) {
  const { cur: win, prev } = rangeWindows(range)
  const cur = sumCells(model, win, filters)
  const old = sumCells(model, prev, filters)
  const date = (d: number) => fmtDay(dayDate(model, d))

  const rateNow = cur.created ? cur.merged / cur.created : 0
  const ratePrev = old.created ? old.merged / old.created : 0
  const ptDiff = Math.round((rateNow - ratePrev) * 100)
  const cpmNow = cur.merged ? cur.cost / cur.merged : 0
  const cpmPrev = old.merged ? old.cost / old.merged : 0
  const vsLabel =
    range === '1D'
      ? 'vs. previous day'
      : range === '1W'
        ? 'vs. previous week'
        : 'vs. previous 30 days'

  const kpis = [
    {
      label: 'PRs created',
      value: `${cur.created}`,
      ...flat(delta(cur.created, old.created, true)),
      caption: `from ${cur.devboxes} devboxes`,
    },
    {
      label: 'Merge rate',
      value: pct(cur.merged, cur.created),
      ...(cur.created && old.created
        ? {
            delta: `${ptDiff >= 0 ? '+' : '−'}${Math.abs(ptDiff)} pts`,
            good: ptDiff >= 0,
          }
        : { delta: '—', good: true }),
      caption: `${cur.merged} merged`,
    },
    {
      label: 'Hours saved',
      value: fmtHrs(cur.hours),
      ...flat(delta(cur.hours, old.hours, true)),
      caption: vsLabel,
    },
    {
      label: 'Tokens consumed',
      value: fmtTok(cur.tokens),
      ...flat(delta(cur.tokens, old.tokens, false)),
      caption: `${fmtCost(cur.cost)} est. cost`,
    },
    {
      label: 'Cost / merged PR',
      value: cur.merged ? fmtCost(cpmNow) : '—',
      ...flat(delta(cpmNow, cpmPrev, false)),
      caption: 'tokens ÷ merged PRs',
    },
  ]

  // series
  const created: { x: string; y: number }[] = []
  const merged: { x: string; y: number }[] = []
  const hourly: number[] = []
  if (range === '1D') {
    const prof = Array.from({ length: 24 }, (_, h) =>
      h < 7
        ? 0.08
        : h < 9
          ? 0.5
          : h < 18
            ? 1 + 0.4 * Math.sin(((h - 9) / 9) * Math.PI)
            : h < 21
              ? 0.35
              : 0.12
    )
    const ps = prof.reduce((s, v) => s + v, 0)
    prof.forEach((p, h) => {
      const x = `${String(h).padStart(2, '0')}:00`
      created.push({ x, y: +((cur.created * p) / ps).toFixed(2) })
      merged.push({ x, y: +((cur.merged * p) / ps).toFixed(2) })
      hourly.push((cur.hours * p) / ps)
    })
  } else {
    for (let d = win[0]; d <= win[1]; d++) {
      const s = sumCells(model, [d, d], filters)
      created.push({ x: date(d), y: s.created })
      merged.push({ x: date(d), y: s.merged })
      hourly.push(s.hours)
    }
  }
  let acc = 0
  const hours = hourly.map((v, i) => {
    acc += v
    return { x: created[i].x, y: +acc.toFixed(1) }
  })
  const rangeText =
    range === '1D' ? date(win[1]) : `${date(win[0])} to ${date(win[1])}`

  // agents (team + range; the agent filter only highlights)
  const agentRows: AgentRow[] = model.agents.map((a) => {
    const r = sumCells(model, win, { team: filters.team, agent: a.id })
    return {
      name: a.id,
      color: agentColor(theme, a.color),
      selected: filters.agent === a.id,
      devboxes: r.devboxes,
      created: r.created,
      merged: r.merged,
      rate: r.created ? r.merged / r.created : null,
      tokens: r.tokens,
      cost: r.cost,
    }
  })

  // users
  const perUser = model.users.map((u) => ({
    u,
    created: 0,
    merged: 0,
    tokens: 0,
    hours: 0,
    byAgent: model.agents.map(() => 0),
  }))
  for (const cell of model.cells) {
    if (!cellMatches(model, cell, win, filters)) continue
    const r = perUser[cell.user]
    r.created += cell.created
    r.merged += cell.merged
    r.tokens += cell.tokens
    r.hours += cell.hours
    r.byAgent[cell.agent] += cell.created
  }
  const active = perUser
    .filter((r) => r.created > 0)
    .sort((a, b) => b.created - a.created || b.merged - a.merged)
  const userRows: UserRow[] = active.slice(0, topN).map((r) => {
    const top = r.byAgent.indexOf(Math.max(...r.byAgent))
    const [first, last] = r.u.name.split('.')
    const agent = model.agents[top]
    return {
      name: r.u.name,
      initials: `${first?.[0] ?? ''}${last?.[0] ?? ''}`.toUpperCase(),
      team: model.teams.find((t) => t.id === r.u.team)?.label ?? r.u.team,
      agent: agent.id,
      prs: r.created,
      merged: r.merged,
      tokens: r.tokens,
      hours: r.hours,
    }
  })

  // tools
  const toolTotal = cur.calls.reduce((s, v) => s + v, 0)
  const topCalls = Math.max(1, ...cur.calls)
  const toolRows = model.tools
    .map((name, i) => ({
      name,
      calls: cur.calls[i],
      share: pct(cur.calls[i], toolTotal),
      barShare: cur.calls[i] / topCalls,
    }))
    .sort((a, b) => b.calls - a.calls)

  return {
    cur,
    kpis,
    created,
    merged,
    hours,
    rangeText,
    agentRows,
    userRows,
    activeUsers: active.length,
    toolRows,
    toolTotal,
  }
}

function flat({ text, good }: { text: string; good: boolean }) {
  return { delta: text, good }
}
