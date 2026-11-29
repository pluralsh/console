import { useApolloClient } from '@apollo/client'
import { ThemeProvider as MuiThemeProvider } from '@mui/material/styles'
import { TreeItem } from '@mui/x-tree-view/TreeItem'
import {
  IconFrame,
  ReloadIcon,
  Spinner,
  Tooltip,
  TrashCanIcon,
} from '@pluralsh/design-system'
import { WorkbenchEmptyText } from 'components/workbenches/common/WorkbenchEmptyState'
import {
  TreeFolderIcon,
  FILE_TREE_ICON_SIZE,
  FileTypeIcon,
  fileTreeMuiTheme,
  StyledTreeView,
  TreeItemIcon,
  TreeItemText,
} from 'components/utils/fileTree'
import { Body2BoldP, Body2P, CaptionP } from 'components/utils/typography/Text'
import {
  useWorkbenchFilesQuery,
  WorkbenchFileFragment,
  WorkbenchFileKind,
} from 'generated/graphql'
import { uniq } from 'lodash'
import { ReactNode, useState } from 'react'
import { PAGE_TOOLBAR_HEIGHT } from 'components/layout/PageToolbar'
import { DragHandleSC } from 'components/ai/chatbot/SidePanelShared'
import { useResizablePane } from 'components/ai/chatbot/useResizeableChatPane'
import styled from 'styled-components'
import { ancestorDirectories } from './workbenchFilePaths'

// directories and status rows get prefixed item ids so selection can tell them from files
const DIR_PREFIX = 'dir:'
const STATUS_PREFIX = 'status:'
const dirItemId = (path: string) => `${DIR_PREFIX}${path}`

export const WORKBENCH_FILES_HEADER_HEIGHT = PAGE_TOOLBAR_HEIGHT

// matches the evals sidebar
const FILE_TREE_MIN_WIDTH = 350
const FILE_TREE_MAX_WIDTH_VW = 50

// owned by the page, which hands the tree's width to the sidebar slot
export const useWorkbenchFileTreePane = () =>
  useResizablePane(FILE_TREE_MIN_WIDTH, FILE_TREE_MAX_WIDTH_VW, undefined, {
    storageKey: 'workbench-file-tree-width',
    handleEdge: 'right',
  })

export function WorkbenchFileTree({
  workbenchId,
  selectedPath,
  onSelect,
  onDelete,
  pane: { calculatedPanelWidth, dragHandleProps, isDragging },
}: {
  workbenchId: string
  selectedPath: Nullable<string>
  onSelect: (path: string) => void
  onDelete: (file: WorkbenchFileFragment) => void
  pane: ReturnType<typeof useWorkbenchFileTreePane>
}) {
  const client = useApolloClient()
  const [refreshing, setRefreshing] = useState(false)
  const [expanded, setExpanded] = useState<string[]>(() =>
    ancestorDirectories(selectedPath).map(dirItemId)
  )
  const [prevSelectedPath, setPrevSelectedPath] = useState(selectedPath)

  // reveal files selected from outside the tree, eg a file reference in a job
  if (selectedPath !== prevSelectedPath) {
    setPrevSelectedPath(selectedPath)
    const required = ancestorDirectories(selectedPath).map(dirItemId)
    if (required.some((id) => !expanded.includes(id)))
      setExpanded(uniq([...expanded, ...required]))
  }

  const refresh = () => {
    setRefreshing(true)
    return client
      .refetchQueries({ include: ['WorkbenchFiles'] })
      .finally(() => setRefreshing(false))
  }

  return (
    <WrapperSC style={{ width: calculatedPanelWidth }}>
      <HeaderSC>
        <Body2BoldP>Files</Body2BoldP>
        <IconFrame
          clickable
          size="small"
          type="tertiary"
          tooltip="Refresh"
          aria-label="Refresh files"
          icon={refreshing ? <Spinner size={12} /> : <ReloadIcon />}
          onClick={refresh}
        />
      </HeaderSC>
      <TreeScrollSC>
        <MuiThemeProvider theme={fileTreeMuiTheme}>
          <StyledTreeView
            itemChildrenIndentation={12}
            expandedItems={expanded}
            onExpandedItemsChange={(_, ids) => setExpanded(ids)}
            selectedItems={selectedPath ?? null}
            onItemSelectionToggle={(_, id, isSelected) => {
              if (
                isSelected &&
                !id.startsWith(DIR_PREFIX) &&
                !id.startsWith(STATUS_PREFIX)
              )
                onSelect(id)
            }}
          >
            <DirectoryEntries
              workbenchId={workbenchId}
              path="/"
              expanded={expanded}
              selectedPath={selectedPath}
              onDelete={onDelete}
              onRefresh={refresh}
            />
          </StyledTreeView>
        </MuiThemeProvider>
      </TreeScrollSC>
      <DragHandleSC
        tabIndex={0}
        $isDragging={isDragging}
        css={{ left: 'auto', right: 0 }}
        {...dragHandleProps}
      />
    </WrapperSC>
  )
}

// each directory only lists its children once it's expanded
function DirectoryEntries({
  workbenchId,
  path,
  expanded,
  selectedPath,
  onDelete,
  onRefresh,
}: {
  workbenchId: string
  path: string
  expanded: string[]
  selectedPath: Nullable<string>
  onDelete: (file: WorkbenchFileFragment) => void
  onRefresh: () => void
}) {
  const isRoot = path === '/'
  const { data, loading, error } = useWorkbenchFilesQuery({
    variables: { id: workbenchId, path },
    fetchPolicy: 'cache-and-network',
  })
  const files = data?.workbench?.files

  if (!files && loading)
    return (
      <StatusItem
        path={path}
        label={
          <>
            <Spinner size={12} /> Loading…
          </>
        }
      />
    )
  if (error && !files)
    return isRoot ? (
      <TreeEmptySC>
        <CaptionP $color="text-danger-light">Couldn’t load files</CaptionP>
        <RetryButtonSC
          type="button"
          onClick={onRefresh}
        >
          Try again
        </RetryButtonSC>
      </TreeEmptySC>
    ) : (
      <StatusItem
        path={path}
        label="Couldn’t load"
      />
    )
  if (!files?.length)
    return isRoot ? (
      <WorkbenchEmptyText>
        No files yet. Attachments and agent outputs will show up here.
      </WorkbenchEmptyText>
    ) : (
      <StatusItem
        path={path}
        label="Empty folder"
      />
    )

  return files.map((file) => {
    if (!file) return null
    const isParentOfSelected =
      file.kind === WorkbenchFileKind.Directory &&
      !!selectedPath?.startsWith(`${file.path}/`)
    const isSelected = file.path === selectedPath

    return file.kind === WorkbenchFileKind.Directory ? (
      <TreeItem
        key={file.path}
        itemId={dirItemId(file.path)}
        className={isParentOfSelected ? 'parent-of-selected' : undefined}
        label={
          <EntryLabel
            name={file.name}
            icon={
              <TreeFolderIcon open={expanded.includes(dirItemId(file.path))} />
            }
            onDelete={() => onDelete(file)}
            deleteLabel={`Delete folder ${file.name}`}
          />
        }
      >
        {expanded.includes(dirItemId(file.path)) ? (
          <DirectoryEntries
            workbenchId={workbenchId}
            path={file.path}
            expanded={expanded}
            selectedPath={selectedPath}
            onDelete={onDelete}
            onRefresh={onRefresh}
          />
        ) : (
          // keeps the expand affordance until the directory is listed
          <StatusItem
            path={file.path}
            label=""
          />
        )}
      </TreeItem>
    ) : (
      <TreeItem
        key={file.path}
        itemId={file.path}
        className={isSelected ? 'file-selected' : undefined}
        label={
          <EntryLabel
            name={file.name}
            icon={
              <FileTypeIcon
                fileName={file.name}
                size={FILE_TREE_ICON_SIZE}
              />
            }
            onDelete={() => onDelete(file)}
            deleteLabel={`Delete ${file.name}`}
          />
        }
      />
    )
  })
}

function EntryLabel({
  name,
  icon,
  onDelete,
  deleteLabel,
}: {
  name: string
  icon: ReactNode
  onDelete: () => void
  deleteLabel: string
}) {
  return (
    <EntryLabelSC>
      <Tooltip label={name}>
        <EntryNameSC>
          <TreeItemIcon>{icon}</TreeItemIcon>
          <TreeItemText>{name}</TreeItemText>
        </EntryNameSC>
      </Tooltip>
      <IconFrame
        className="delete"
        clickable
        size="xsmall"
        type="tertiary"
        tooltip="Delete"
        aria-label={deleteLabel}
        icon={<TrashCanIcon color="icon-danger" />}
        // keeps the tree from selecting or toggling the row
        onMouseDown={(e) => e.stopPropagation()}
        onClick={(e) => {
          e.stopPropagation()
          onDelete()
        }}
      />
    </EntryLabelSC>
  )
}

function StatusItem({ path, label }: { path: string; label: ReactNode }) {
  return (
    <TreeItem
      itemId={`${STATUS_PREFIX}${path}`}
      disabled
      label={
        <Body2P
          $color="text-xlight"
          css={{ display: 'flex', alignItems: 'center', gap: '0.375rem' }}
        >
          {label}
        </Body2P>
      }
    />
  )
}

const EntryLabelSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  width: '100%',
  minWidth: 0,
  gap: 4,
  '.delete': { opacity: 0, flexShrink: 0 },
  '&:hover .delete, .delete:focus-visible': { opacity: 1 },
})

const EntryNameSC = styled.div({
  display: 'flex',
  alignItems: 'center',
  flex: 1,
  minWidth: 0,
})

const WrapperSC = styled.div(({ theme }) => ({
  alignSelf: 'stretch',
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  height: '100%',
  minHeight: 0,
  overflow: 'hidden',
  position: 'relative',
}))

const HeaderSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  boxSizing: 'border-box',
  height: WORKBENCH_FILES_HEADER_HEIGHT,
  flexShrink: 0,
  padding: `0 ${theme.spacing.medium}`,
  borderBottom: theme.borders.hairline,
}))

const TreeScrollSC = styled.div(({ theme }) => ({
  flex: 1,
  minHeight: 0,
  overflow: 'auto',
  padding: theme.spacing.small,
}))

const TreeEmptySC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'flex-start',
  gap: theme.spacing.xsmall,
  padding: `${theme.spacing.xsmall} ${theme.spacing.xxsmall}`,
}))

const RetryButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.caption,
  color: theme.colors['text-light'],
  padding: 0,
  '&:hover': { color: theme.colors.text },
}))
