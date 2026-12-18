import { ThemeProvider as MuiThemeProvider } from '@mui/material/styles'
import { TreeItem, treeItemClasses } from '@mui/x-tree-view/TreeItem'
import {
  Chip,
  GitCompareIcon,
  IconFrame,
  ReloadIcon,
  Spinner,
  Tooltip,
} from '@pluralsh/design-system'
import {
  FILE_TREE_GLYPH_SIZE,
  TreeFolderIcon,
  FILE_TREE_ICON_SIZE,
  FileTypeIcon,
  fileTreeMuiTheme,
  StyledTreeView,
  TreeItemIcon,
  TreeItemText,
} from 'components/utils/fileTree'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { CaptionP } from 'components/utils/typography/Text'
import { useState } from 'react'
import { createPortal } from 'react-dom'
import styled, { DefaultTheme } from 'styled-components'
import {
  ALL_CHANGES,
  buildChangeTree,
  CHANGE_STATUS_LABELS,
  CHANGE_STATUS_LETTERS,
  ChangeTreeNode,
  changeTreeDirIds,
  useDevboxChanges,
} from './devboxChanges'
import {
  DevboxLoadError,
  DevboxNotRunning,
  DevboxUnavailable,
} from './DevboxUnavailable'
import { DevboxChangedFile } from './devboxWorkspaceApi'

// the changes tab lists what changed; picking a file shows its diff in the main view
export function DevboxDiffTab({
  instanceId,
  live,
  selected,
  onSelect,
  headerActions,
}: {
  instanceId: string
  live: boolean
  selected: Nullable<string>
  onSelect: (change: string) => void
  headerActions?: Nullable<HTMLElement>
}) {
  const { groups, error, loading, refetch } = useDevboxChanges(
    instanceId,
    live,
    { poll: true }
  )
  const [collapsed, setCollapsed] = useState<string[]>([])

  if (!live)
    return (
      <PaddedSC>
        <DevboxNotRunning
          instanceId={instanceId}
          action="see its changes"
        />
      </PaddedSC>
    )

  const tree = buildChangeTree(groups ?? [])
  const dirIds = changeTreeDirIds(tree)
  const fileCount = (groups ?? []).reduce((n, g) => n + g.files.length, 0)

  return (
    <TreeSC>
      {headerActions &&
        createPortal(
          <IconFrame
            clickable
            icon={loading && groups ? <Spinner size={14} /> : <ReloadIcon />}
            onClick={() => refetch()}
            tooltip="Refresh changes"
          />,
          headerActions
        )}
      {error && groups && (
        <PaddedSC>
          <CaptionP $color="text-warning-light">
            Couldn't refresh changes, so these may be out of date:{' '}
            {error.message}
          </CaptionP>
        </PaddedSC>
      )}
      {error && !groups ? (
        <PaddedSC>
          <DevboxLoadError
            what="changes"
            error={error}
          />
        </PaddedSC>
      ) : !groups ? (
        <SkeletonsSC>
          <RectangleSkeleton $width={180} />
          <RectangleSkeleton $width={240} />
          <RectangleSkeleton $width={210} />
        </SkeletonsSC>
      ) : !fileCount ? (
        <PaddedSC>
          <DevboxUnavailable
            title="No changes yet"
            message="Edits made by agents or in the terminal show up here."
          />
        </PaddedSC>
      ) : (
        <MuiThemeProvider theme={fileTreeMuiTheme}>
          <StyledTreeView
            itemChildrenIndentation={12}
            expandedItems={dirIds.filter((id) => !collapsed.includes(id))}
            onExpandedItemsChange={(_, ids) =>
              setCollapsed(dirIds.filter((id) => !ids.includes(id)))
            }
            selectedItems={selected ?? null}
            onItemSelectionToggle={(_, id, isSelected) => {
              if (isSelected && !dirIds.includes(id)) onSelect(id)
            }}
          >
            <TreeItem
              itemId={ALL_CHANGES}
              label={
                <RowSC>
                  <TreeItemIcon>
                    <GitCompareIcon size={FILE_TREE_GLYPH_SIZE} />
                  </TreeItemIcon>
                  <TreeItemText>All changes</TreeItemText>
                  <MetaSC>
                    <CaptionP $color="text-xlight">{fileCount}</CaptionP>
                  </MetaSC>
                </RowSC>
              }
            />
            {tree.map((node) => (
              <ChangeTreeItem
                key={node.id}
                node={node}
                selected={selected}
                collapsed={collapsed}
              />
            ))}
          </StyledTreeView>
        </MuiThemeProvider>
      )}
    </TreeSC>
  )
}

function ChangeTreeItem({
  node,
  selected,
  collapsed,
}: {
  node: ChangeTreeNode
  selected: Nullable<string>
  collapsed: string[]
}) {
  if (node.kind === 'file')
    return (
      <TreeItem
        itemId={node.id}
        className={node.id === selected ? 'file-selected' : undefined}
        label={
          <RowSC title={node.file.path}>
            <TreeItemIcon>
              <FileTypeIcon
                fileName={node.name}
                size={FILE_TREE_ICON_SIZE}
              />
            </TreeItemIcon>
            <NameSC $deleted={node.file.status === 'deleted'}>
              {node.name}
            </NameSC>
            <MetaSC>
              <FileStat file={node.file} />
              <Tooltip
                label={
                  CHANGE_STATUS_LABELS[node.file.status ?? ''] ?? 'Modified'
                }
                placement="top"
              >
                <StatusLetterSC $status={node.file.status}>
                  {CHANGE_STATUS_LETTERS[node.file.status ?? ''] ?? 'M'}
                </StatusLetterSC>
              </Tooltip>
            </MetaSC>
          </RowSC>
        }
      />
    )
  return (
    <TreeItem
      itemId={node.id}
      className={
        selected && descendantIds(node).includes(selected)
          ? 'parent-of-selected'
          : undefined
      }
      label={
        <RowSC>
          <TreeItemIcon>
            <TreeFolderIcon open={!collapsed.includes(node.id)} />
          </TreeItemIcon>
          <TreeItemText>{node.name}</TreeItemText>
          {node.repository?.branch && (
            <MetaSC>
              <Chip size="small">{node.repository.branch}</Chip>
            </MetaSC>
          )}
        </RowSC>
      }
    >
      {node.children.map((child) => (
        <ChangeTreeItem
          key={child.id}
          node={child}
          selected={selected}
          collapsed={collapsed}
        />
      ))}
    </TreeItem>
  )
}

function FileStat({ file }: { file: DevboxChangedFile }) {
  if (file.binary) return <CaptionP $color="text-xlight">bin</CaptionP>
  return (
    <>
      {!!file.additions && <AddSC>+{file.additions}</AddSC>}
      {!!file.deletions && <DelSC>−{file.deletions}</DelSC>}
    </>
  )
}

const descendantIds = (node: ChangeTreeNode): string[] =>
  node.kind === 'file' ? [node.id] : node.children.flatMap(descendantIds)

const statusColor = (theme: DefaultTheme, status: Nullable<string>) => {
  switch (status) {
    case 'deleted':
    case 'conflicted':
      return theme.colors['text-danger']
    case 'added':
    case 'untracked':
      return theme.colors['text-success']
    case 'renamed':
    case 'copied':
      return theme.colors['text-primary-accent']
    // modified, like the letter an unknown status falls back to
    default:
      return theme.colors['text-warning']
  }
}

const TreeSC = styled.div(({ theme }) => ({
  flex: 1,
  minWidth: 0,
  overflow: 'auto',
  padding: theme.spacing.small,
  backgroundColor: theme.colors['fill-accent'],
  [`&& .${treeItemClasses.content}`]: {
    ...theme.partials.text.caption,
    padding: `${theme.spacing.xxxsmall} ${theme.spacing.xsmall}`,
  },
}))

const RowSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  flex: 1,
  minWidth: 0,
  marginLeft: '0.375rem',
})

const NameSC = styled(TreeItemText)<{ $deleted: boolean }>(({ $deleted }) => ({
  textDecoration: $deleted ? 'line-through' : undefined,
}))

const MetaSC = styled.span(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flexShrink: 0,
  marginLeft: 'auto',
  paddingLeft: theme.spacing.small,
}))

const AddSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-success'],
}))

const DelSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-danger'],
}))

const StatusLetterSC = styled.span<{ $status: Nullable<string> }>(
  ({ theme, $status }) => ({
    ...theme.partials.text.caption,
    fontWeight: 600,
    width: 12,
    textAlign: 'center',
    color: statusColor(theme, $status),
  })
)

const SkeletonsSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  padding: theme.spacing.xsmall,
}))

const PaddedSC = styled.div(({ theme }) => ({ padding: theme.spacing.medium }))
