import unescape from 'lodash/unescape'
import { isNonNullable } from 'utils/isNonNullable'
import {
  DevboxEntityFragment,
  DevboxPlanDocumentFragment,
} from 'generated/graphql'
import { DEVBOX_PLAN_TAG } from 'components/ai/chatbot/devboxChips'

// Where each coding agent keeps the plan documents it writes (a plan is a
// markdown file, never a repo file). Matching on the path means a plan is found
// the moment the agent touches it, whichever agent wrote it:
//   claude    ~/.claude/plans/<slug>.md
//   opencode  <worktree>/.opencode/plans/<ts>-<slug>.md, or ~/.local/share/opencode/plans/
//   gemini    ~/.gemini/tmp/<project>/plans/<name>.md
//   any       ~/.threads/<id>/.plans/<name>.md, where the daemon keeps plans no agent file backs
const PLAN_PATHS = [
  /\/\.claude\/plans\/[^/]+\.md$/i,
  /\/\.opencode\/plans\/[^/]+\.md$/i,
  /\/opencode\/plans\/[^/]+\.md$/i,
  /\/\.gemini\/tmp\/[^/]+\/plans\/[^/]+\.md$/i,
  /\/\.plans\/[^/]+\.md$/i,
]

export const isPlanPath = (path: Nullable<string>) =>
  !!path && PLAN_PATHS.some((re) => re.test(path))

export type DevboxPlan = {
  path: string
  title: string
  // when the thread last touched it
  updatedAt?: Nullable<string>
}

// the tag however the agent spelled it: attributes in any order, either quote
const TAG = new RegExp(`<${DEVBOX_PLAN_TAG}\\b([^>]*?)/?>`, 'g')
const ATTRIBUTE = /([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g

// the attributes the markdown renderer would hand the chip, entities decoded
function tagAttributes(source: string) {
  const attrs: Record<string, string> = {}
  for (const [, name, double, single] of source.matchAll(ATTRIBUTE))
    attrs[name.toLowerCase()] = unescape(double ?? single)
  return attrs
}

// "2026-1-3-token-federation.md" -> "token federation"
export function planNameFromPath(path: string) {
  const base = path.split('/').pop() ?? path
  return (
    base
      .replace(/\.md$/i, '')
      .replace(/^[\d-]+(?=[a-z])/i, '')
      .replace(/[-_]+/g, ' ')
      .trim() || base
  )
}

// a plan's first heading, else the first line
export function planTitleFromText(text: Nullable<string>): Nullable<string> {
  if (!text) return null
  for (const line of text.split('\n')) {
    const trimmed = line.trim()
    if (!trimmed) continue
    return trimmed.replace(/^#+\s*/, '').slice(0, 120) || null
  }
  return null
}

const asRecord = (v: unknown): Record<string, unknown> =>
  v && typeof v === 'object' ? (v as Record<string, unknown>) : {}
const asString = (v: unknown) => (typeof v === 'string' ? v : null)

// the plan files a tool call touches, with their text when the call carried it
function toolCallPlans(entity: DevboxEntityFragment) {
  const call = entity.toolCall
  if (!call) return []
  const found = new Map<string, Nullable<string>>()
  const add = (path: Nullable<string>, text?: Nullable<string>) => {
    if (path && isPlanPath(path)) found.set(path, text ?? found.get(path))
  }
  const input = asRecord(call.rawInput)
  const inputText = asString(input.content) ?? asString(input.new_string)
  for (const key of ['file_path', 'filePath', 'path'])
    add(asString(input[key]), inputText)
  for (const loc of call.locations ?? []) add(loc?.path)
  for (const c of call.content ?? []) {
    if (c && 'path' in c && 'newText' in c) add(c.path, c.newText)
  }
  return [...found]
}

// plan paths an agent mentioned with the plan chip in a message
function mentionedPlans(entity: DevboxEntityFragment) {
  const blocks = entity.message?.content ?? []
  return blocks.flatMap((b) => {
    const text = b && 'text' in b ? b.text : null
    return text
      ? [...text.matchAll(TAG)].flatMap(([, source]) => {
          const { path, title } = tagAttributes(source)
          return path ? [{ path, title }] : []
        })
      : []
  })
}

type EntityPlans = {
  written: [string, Nullable<string>][]
  mentioned: { path: string; title?: string }[]
}

// a delta replaces only the entity it patches, so the rest are read once
const entityCache = new WeakMap<DevboxEntityFragment, EntityPlans>()

function entityPlans(entity: DevboxEntityFragment): EntityPlans {
  let found = entityCache.get(entity)
  if (!found) {
    found = {
      written: toolCallPlans(entity),
      mentioned: mentionedPlans(entity),
    }
    entityCache.set(entity, found)
  }
  return found
}

/**
 * The plans in one thread's entities, newest touched first: every plan file its
 * tool calls wrote or read, and every plan its messages linked.
 */
export function extractPlans(
  entities: Nullable<DevboxEntityFragment[]>
): DevboxPlan[] {
  const plans = new Map<string, DevboxPlan & { order: number }>()
  const upsert = (
    path: string,
    order: number,
    updatedAt: Nullable<string>,
    title?: Nullable<string>
  ) => {
    const prev = plans.get(path)
    plans.set(path, {
      path,
      title: title || prev?.title || planNameFromPath(path),
      updatedAt: updatedAt ?? prev?.updatedAt,
      order,
    })
  }
  ;(entities ?? []).filter(isNonNullable).forEach((entity, i) => {
    const at = entity.updatedAt ?? entity.createdAt
    const { written, mentioned } = entityPlans(entity)
    for (const [path, text] of written)
      upsert(path, i, at, planTitleFromText(text))
    for (const { path, title } of mentioned)
      if (isPlanPath(path) || path.endsWith('.md')) upsert(path, i, at, title)
  })
  return [...plans.values()]
    .sort((a, b) => b.order - a.order)
    .map(({ order: _order, ...plan }) => plan)
}

/**
 * A thread's plans as the daemon lists them (it knows every plan the thread's tool calls touched, and its own
 * plan directories) plus any the timeline has shown that the list hasn't caught up with yet, newest first.
 */
export function mergePlans(
  listed: Nullable<Nullable<DevboxPlanDocumentFragment>[]>,
  seen: DevboxPlan[]
): DevboxPlan[] {
  const merged = new Map<string, DevboxPlan>()
  // the timeline's own order is by when the thread touched them, which the plans it saw keep
  for (const plan of seen) merged.set(plan.path, plan)
  for (const doc of (listed ?? []).filter(isNonNullable)) {
    merged.set(doc.path, {
      path: doc.path,
      title: doc.title || planNameFromPath(doc.path),
      updatedAt: doc.modifiedAt,
    })
  }
  return [...merged.values()].sort(
    (a, b) => time(b.updatedAt) - time(a.updatedAt)
  )
}

const time = (at: Nullable<string>) => (at ? new Date(at).getTime() : 0)
