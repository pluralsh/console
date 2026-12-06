import {
  billedTokenCount,
  formatTokenCount,
} from 'components/workbenches/common/workbenchUsage'
import {
  DevboxThreadFragment,
  DevboxThreadKind,
  DevboxThreadStatus,
  DevboxUsageFragment,
} from 'generated/graphql'
import { DefaultTheme } from 'styled-components'
import { isNonNullable } from 'utils/isNonNullable'
import { threadTitle } from './devboxThreads'

export type UsageLevel = 'none' | 'ok' | 'high' | 'full'

export type UsageThread = Pick<
  DevboxThreadFragment,
  'id' | 'kind' | 'title' | 'agentTitle'
> & {
  status?: Nullable<DevboxThreadStatus>
  parent?: Nullable<{ id: string }>
  usage?: Nullable<DevboxUsageFragment>
}

export type UsageRow = {
  id: string
  title: string
  depth: number
  tokens: number
  cost: Nullable<number>
  // deleted sessions stay in the totals: their tokens and cost were still spent
  deleted: boolean
}

const HIGH_CONTEXT = 0.7
const FULL_CONTEXT = 0.9

// how full the context window is, when the agent reports its size
export function contextShare(usage: Nullable<DevboxUsageFragment>) {
  const used = usage?.contextUsed ?? 0
  const size = usage?.contextSize ?? 0
  if (size <= 0 || used <= 0) return size > 0 ? 0 : null
  return Math.min(used / size, 1)
}

export function contextLevel(usage: Nullable<DevboxUsageFragment>): UsageLevel {
  const share = contextShare(usage)
  if (share == null) return 'none'
  if (share >= FULL_CONTEXT) return 'full'
  if (share >= HIGH_CONTEXT) return 'high'
  return 'ok'
}

export function usageLevelColor(theme: DefaultTheme, level: UsageLevel) {
  switch (level) {
    case 'full':
      return theme.colors['icon-danger']
    case 'high':
      return theme.colors['icon-warning']
    case 'ok':
      return theme.colors['icon-info']
    default:
      return theme.colors['icon-xlight']
  }
}

export const percentLabel = (share: number) => `${Math.round(share * 100)}%`

export const isSubscriptionBilled = (billing: Nullable<string>) =>
  billing === 'subscription'

// a cost of zero is a real answer only when the agent priced the session
export function usageCost(usage: Nullable<DevboxUsageFragment>) {
  const cost = usage?.totalCost
  return typeof cost === 'number' && Number.isFinite(cost) && cost > 0
    ? cost
    : null
}

export function formatUsageCost(
  cost: Nullable<number>,
  currency?: Nullable<string>
) {
  if (cost == null) return undefined
  const format = (code: string) =>
    new Intl.NumberFormat('en-US', {
      style: 'currency',
      currency: code,
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    }).format(cost)
  try {
    return format(currency || 'USD')
  } catch {
    // not a currency code Intl knows
    return format('USD')
  }
}

export function hasUsage(usage: Nullable<DevboxUsageFragment>) {
  return (
    contextShare(usage) != null ||
    billedTokenCount(usage) > 0 ||
    usageCost(usage) != null
  )
}

// the one line the meter's tooltip shows
export function usageSummary(usage: Nullable<DevboxUsageFragment>) {
  if (!hasUsage(usage)) return 'No usage reported yet'
  const share = contextShare(usage)
  const tokens = billedTokenCount(usage)
  return [
    share != null && `Context: ${percentLabel(share)}`,
    tokens > 0 && `${formatTokenCount(tokens)} tokens`,
    formatUsageCost(usageCost(usage), usage?.currency),
  ]
    .filter(Boolean)
    .join(' · ')
}

// the sessions to account for: the live list, which updates as turns run, plus
// any only the usage query knows about (deleted ones)
export function mergeUsageThreads<T extends { id: string }>(
  live: Nullable<Nullable<T>[]>,
  all: Nullable<Nullable<T>[]>
): T[] {
  const merged = new Map<string, T>()
  for (const t of [...(all ?? []), ...(live ?? [])]) if (t) merged.set(t.id, t)
  return [...merged.values()]
}

// every session of an instance that reported usage, subagents under the thread
// that started them
export function instanceUsageRows(
  threads: Nullable<Nullable<UsageThread>[]>
): UsageRow[] {
  const all = (threads ?? []).filter(isNonNullable)
  const ids = new Set(all.map((t) => t.id))
  const children = new Map<string, UsageThread[]>()
  const roots: UsageThread[] = []
  for (const t of all) {
    const parentId = t.parent?.id
    if (parentId && parentId !== t.id && ids.has(parentId))
      children.set(parentId, [...(children.get(parentId) ?? []), t])
    else roots.push(t)
  }

  const rows: UsageRow[] = []
  const seen = new Set<string>()
  const visit = (t: UsageThread, depth: number) => {
    if (seen.has(t.id)) return
    seen.add(t.id)
    const below = children.get(t.id) ?? []
    const start = rows.length
    if (billedTokenCount(t.usage) > 0 || usageCost(t.usage) != null)
      rows.push({
        id: t.id,
        title:
          threadTitle(t) ||
          (t.kind === DevboxThreadKind.Subagent ? 'Subagent' : 'Session'),
        depth,
        tokens: billedTokenCount(t.usage),
        cost: usageCost(t.usage),
        deleted: t.status === DevboxThreadStatus.Deleted,
      })
    const shown = rows.length > start
    below.forEach((c) => visit(c, shown ? depth + 1 : depth))
  }
  roots.forEach((t) => visit(t, 0))
  return rows
}

export function usageTotals(rows: UsageRow[]) {
  const priced = rows.filter((r) => r.cost != null)
  return {
    tokens: rows.reduce((sum, r) => sum + r.tokens, 0),
    cost: priced.length
      ? priced.reduce((sum, r) => sum + (r.cost ?? 0), 0)
      : null,
  }
}
