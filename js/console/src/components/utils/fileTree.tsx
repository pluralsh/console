import { createTheme } from '@mui/material/styles'
import { FolderIcon, FolderOpenIcon } from '@pluralsh/design-system'
import { SimpleTreeView } from '@mui/x-tree-view/SimpleTreeView'
import { treeItemClasses } from '@mui/x-tree-view/TreeItem'
import { TRUNCATE_LEFT } from 'components/utils/truncate'
import styled, { useTheme } from 'styled-components'
import { getFileTypeIconKey } from 'utils/file'

// trees read as secondary navigation, a step below body text, with icons sized to match
export const FILE_TREE_ICON_SIZE = 14
export const FILE_TREE_GLYPH_SIZE = 12
export function TreeFolderIcon({ open }: { open: boolean }) {
  return open ? (
    <FolderOpenIcon size={FILE_TREE_GLYPH_SIZE} />
  ) : (
    <FolderIcon size={FILE_TREE_GLYPH_SIZE} />
  )
}

export const FILE_TREE_TEXT = {
  fontSize: '0.8125rem',
  lineHeight: '1.25rem',
} as const

export const StyledTreeView = styled(SimpleTreeView)(({ theme }) => ({
  height: '100%',
  width: '100%',

  [`& .${treeItemClasses.root}`]: {
    marginBottom: theme.spacing.xxxsmall,
    width: '100%',
    paddingLeft: '0.125rem',
  },

  [`& .${treeItemClasses.content}`]: {
    borderRadius: theme.borderRadiuses.medium,
    padding: `${theme.spacing.xxsmall} ${theme.spacing.xsmall}`,
    ...theme.partials.text.body2,
    ...FILE_TREE_TEXT,
    color: theme.colors['text-light'],
    width: '100%',
    minWidth: 0,
    display: 'flex',
    overflow: 'hidden',
    gap: theme.spacing.xxsmall,

    '&:hover': {
      backgroundColor: theme.colors['fill-zero-hover'],
    },

    '&.Mui-focused, &.Mui-selected, &.Mui-selected.Mui-focused': {
      backgroundColor: theme.colors['fill-zero-selected'],
      color: theme.colors.text,
    },
  },

  [`& .${treeItemClasses.iconContainer}`]: {
    width: FILE_TREE_GLYPH_SIZE,
    color: theme.colors['icon-light'],

    '& svg': {
      fontSize: FILE_TREE_GLYPH_SIZE,
    },
  },

  [`& .${treeItemClasses.label}`]: {
    display: 'flex',
    alignItems: 'center',
    padding: 0,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
    minWidth: 0,
  },

  [`& .${treeItemClasses.groupTransition}`]: {
    paddingLeft:
      'calc(var(--TreeView-itemChildrenIndentation) - max(0rem, (var(--TreeView-itemDepth) - 2) * 0.75rem))',
    borderLeft: `1px solid ${theme.colors.border}`,
    margin: `0.125rem 0 0.125rem 0.875rem`,
  },

  [`& .${treeItemClasses.root}.parent-of-selected > .${treeItemClasses.groupTransition}:has(.${treeItemClasses.root}.file-selected)`]:
    {
      borderLeftColor: theme.colors['border-fill-two'],
    },
}))

export const TreeItemIcon = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'center',
  // folders and files of different glyph sizes still line their names up
  width: FILE_TREE_ICON_SIZE,
  marginRight: theme.spacing.xsmall,
  color: theme.colors['icon-default'],
  flexShrink: 0,
}))

export const TreeItemText = styled.span({
  ...TRUNCATE_LEFT,
  minWidth: 0,
})

// mui components need a proper mui theme where theme.spacing is a function
// otherwise a styled-components theme leaks in and crashes things
export const fileTreeMuiTheme = createTheme()

const FILE_TYPE_ICON_PATH = '/file-type-icons' as const
const FILE_ICON_SIZE = 18

const FILE_TYPE_ICONS: Readonly<Record<string, string>> = {
  dockerfile: `${FILE_TYPE_ICON_PATH}/file_type_docker.svg`,
  helmignore: `${FILE_TYPE_ICON_PATH}/file_type_helm.svg`,
  json: `${FILE_TYPE_ICON_PATH}/file_type_json.svg`,
  yaml: `${FILE_TYPE_ICON_PATH}/file_type_light_yaml.svg`,
  yml: `${FILE_TYPE_ICON_PATH}/file_type_light_yaml.svg`,
  md: `${FILE_TYPE_ICON_PATH}/file_type_markdown.svg`,
  markdown: `${FILE_TYPE_ICON_PATH}/file_type_markdown.svg`,
  license: `${FILE_TYPE_ICON_PATH}/file_type_license.svg`,
  liquid: `${FILE_TYPE_ICON_PATH}/file_type_liquid.svg`,
  lua: `${FILE_TYPE_ICON_PATH}/file_type_lua.svg`,
  toml: `${FILE_TYPE_ICON_PATH}/file_type_light_toml.svg`,
  tpl: `${FILE_TYPE_ICON_PATH}/file_type_templ.svg`,
  tpl_: `${FILE_TYPE_ICON_PATH}/file_type_templ.svg`,
  txt: `${FILE_TYPE_ICON_PATH}/file_type_text.svg`,
} as const

export function FileTypeIcon({
  fileName,
  size = FILE_ICON_SIZE,
}: {
  fileName: string
  size?: number
}) {
  const iconKey = getFileTypeIconKey(fileName)
  const iconPath = iconKey ? FILE_TYPE_ICONS[iconKey.toLowerCase()] : undefined

  if (iconPath) {
    return (
      <img
        src={iconPath}
        alt={iconKey}
        width={size}
        height={size}
      />
    )
  }

  return (
    <FileTypeTextIcon
      extension={iconKey ?? ''}
      size={size}
    />
  )
}

function FileTypeTextIcon({
  extension,
  size,
}: {
  extension: string
  size: number
}) {
  const theme = useTheme()

  return (
    <div
      css={{
        width: size,
        height: size,
        color: theme.colors['text-success'],
        fontFamily: theme.fontFamilies.sans,
        fontWeight: 600,
        fontSize: Math.round(size / 2),
        lineHeight: 1,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        flexShrink: 0,
      }}
    >
      {extension.toLowerCase().slice(0, 3)}
    </div>
  )
}
