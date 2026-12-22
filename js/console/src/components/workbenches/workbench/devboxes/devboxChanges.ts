import { uniqBy } from 'lodash'
import {
  useDevboxChangesQuery,
  useDevboxInstanceQuery,
} from 'generated/graphql'
import { useMemo } from 'react'
import { useSearchParams } from 'react-router-dom'
import { WORKBENCH_DEVBOX_THREAD_QUERY_PARAM } from 'routes/workbenchesRoutesConsts'
import { rootThread, selectedThread } from './devboxThreads'
import {
  DevboxChangedFile,
  DevboxChangeGroup,
  toChangeGroups,
} from './devboxWorkspaceApi'

// the change selection that shows every diff at once
export const ALL_CHANGES = '*'

const POLL_INTERVAL = 15_000

// a changed file's selection key, which is also the path the files api reads it at
export const changeKey = (group: DevboxChangeGroup, file: DevboxChangedFile) =>
  group.path ? `${group.path}/${file.path}` : file.path

// The thread in view's changes: its own worktrees, or the main checkouts if
// it works in those (a subagent's are the thread it works for). Without a
// thread the box would report every thread's worktrees at once.
export function useDevboxChangesThread(instanceId: Nullable<string>) {
  const [params] = useSearchParams()
  // shares the instance view's query, so this costs no request
  const { data } = useDevboxInstanceQuery({
    variables: { id: instanceId ?? '' },
    skip: !instanceId,
    fetchPolicy: 'cache-first',
  })
  const threads = data?.devboxInstance?.threads
  const threadId = rootThread(
    threads,
    selectedThread(threads, params.get(WORKBENCH_DEVBOX_THREAD_QUERY_PARAM))
  )?.id
  return { threadId, ready: !!data }
}

// every view of the changes shares one query per thread, so a refresh in any
// updates them all
export function useDevboxChanges(
  instanceId: Nullable<string>,
  live: boolean,
  { poll = false }: { poll?: boolean } = {}
) {
  const { threadId, ready } = useDevboxChangesThread(instanceId)
  const { data, previousData, error, loading, refetch } = useDevboxChangesQuery(
    {
      variables: { instanceId: instanceId ?? '', threadId, includeDiff: true },
      // waits for the threads, rather than flashing every thread's changes
      skip: !instanceId || !live || !ready,
      fetchPolicy: 'cache-and-network',
      nextFetchPolicy: 'cache-first',
      pollInterval: poll ? POLL_INTERVAL : 0,
      notifyOnNetworkStatusChange: true,
    }
  )
  const current = data ?? previousData
  const groups = useMemo(
    () =>
      current
        ? toChangeGroups(current).filter((g) => g.files.length)
        : undefined,
    [current]
  )
  return { groups, error, loading, refetch }
}

export type DevboxChangeStat = {
  files: number
  additions: number
  deletions: number
}

// outstanding lines across the thread in view's repos, for badging the
// Changes tab
export function useDevboxChangeStat(
  instanceId: Nullable<string>,
  live: boolean
): DevboxChangeStat {
  const { groups } = useDevboxChanges(instanceId, live, { poll: true })
  return useMemo(() => {
    const stat = { files: 0, additions: 0, deletions: 0 }
    for (const group of groups ?? [])
      for (const file of group.files) {
        stat.files += 1
        stat.additions += file.additions ?? 0
        stat.deletions += file.deletions ?? 0
      }
    return stat
  }, [groups])
}

export function findChange(
  groups: Nullable<DevboxChangeGroup[]>,
  key: string
): Nullable<{ group: DevboxChangeGroup; file: DevboxChangedFile }> {
  for (const group of groups ?? [])
    for (const file of group.files)
      if (changeKey(group, file) === key) return { group, file }
  return null
}

export type ChangeTreeNode =
  | {
      kind: 'dir'
      id: string
      name: string
      children: ChangeTreeNode[]
      repository?: DevboxChangeGroup
    }
  | { kind: 'file'; id: string; name: string; file: DevboxChangedFile }

// repositories, then directories, with single-directory chains folded into one row as
// in `monolith / src`; the repository row stays even when it's the only one, since a
// workspace holds many checkouts
export function buildChangeTree(groups: DevboxChangeGroup[]): ChangeTreeNode[] {
  // tree item ids must be unique, and older boxes can name a checkout or a file twice (a path dropped from the
  // index but still on disk is both deleted and untracked), so the first of each wins
  const seen = new Set<string>()
  const repoTrees = uniqBy(groups, (g) => g.path ?? g.repository).map(
    (group) => {
      const root: ChangeTreeNode & { kind: 'dir' } = {
        kind: 'dir',
        id: `repo:${group.path ?? group.repository}`,
        name: group.repository,
        children: [],
        repository: group,
      }
      for (const file of group.files) {
        const key = changeKey(group, file)
        if (seen.has(key)) continue
        seen.add(key)
        const parts = file.path.split('/')
        let dir = root
        for (const [i, part] of parts.slice(0, -1).entries()) {
          const id = `${root.id}/${parts.slice(0, i + 1).join('/')}`
          let next = dir.children.find(
            (c): c is ChangeTreeNode & { kind: 'dir' } =>
              c.kind === 'dir' && c.id === id
          )
          if (!next) {
            next = { kind: 'dir', id, name: part, children: [] }
            dir.children.push(next)
          }
          dir = next
        }
        dir.children.push({
          kind: 'file',
          id: key,
          name: parts.at(-1) ?? file.path,
          file,
        })
      }
      return { ...root, children: root.children.map(fold).sort(byKind) }
    }
  )
  return repoTrees
}

function fold(node: ChangeTreeNode): ChangeTreeNode {
  if (node.kind === 'file') return node
  let dir = node
  while (dir.children.length === 1 && dir.children[0].kind === 'dir') {
    const [only] = dir.children
    dir = { ...only, name: `${dir.name} / ${only.name}` }
  }
  return { ...dir, children: dir.children.map(fold).sort(byKind) }
}

const byKind = (a: ChangeTreeNode, b: ChangeTreeNode) =>
  Number(b.kind === 'dir') - Number(a.kind === 'dir') ||
  a.name.localeCompare(b.name)

// directory rows the tree starts expanded with
export function changeTreeDirIds(nodes: ChangeTreeNode[]): string[] {
  return nodes.flatMap((n) =>
    n.kind === 'dir' ? [n.id, ...changeTreeDirIds(n.children)] : []
  )
}

export const CHANGE_STATUS_LETTERS: Record<string, string> = {
  added: 'A',
  modified: 'M',
  deleted: 'D',
  renamed: 'R',
  copied: 'C',
  untracked: 'U',
  conflicted: '!',
  type_changed: 'T',
}
