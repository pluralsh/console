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

// vscode-icons (MIT, see public/file-type-icons/LICENSE-vscode-icons), keyed by
// getFileTypeIconKey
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
  go: `${FILE_TYPE_ICON_PATH}/file_type_go.svg`,
  gomod: `${FILE_TYPE_ICON_PATH}/file_type_go_package.svg`,
  py: `${FILE_TYPE_ICON_PATH}/file_type_python.svg`,
  pyi: `${FILE_TYPE_ICON_PATH}/file_type_python.svg`,
  js: `${FILE_TYPE_ICON_PATH}/file_type_js.svg`,
  mjs: `${FILE_TYPE_ICON_PATH}/file_type_js.svg`,
  cjs: `${FILE_TYPE_ICON_PATH}/file_type_js.svg`,
  ts: `${FILE_TYPE_ICON_PATH}/file_type_typescript.svg`,
  mts: `${FILE_TYPE_ICON_PATH}/file_type_typescript.svg`,
  cts: `${FILE_TYPE_ICON_PATH}/file_type_typescript.svg`,
  jsx: `${FILE_TYPE_ICON_PATH}/file_type_reactjs.svg`,
  tsx: `${FILE_TYPE_ICON_PATH}/file_type_reactts.svg`,
  sh: `${FILE_TYPE_ICON_PATH}/file_type_shell.svg`,
  bash: `${FILE_TYPE_ICON_PATH}/file_type_shell.svg`,
  zsh: `${FILE_TYPE_ICON_PATH}/file_type_shell.svg`,
  sql: `${FILE_TYPE_ICON_PATH}/file_type_sql.svg`,
  tf: `${FILE_TYPE_ICON_PATH}/file_type_terraform.svg`,
  tfvars: `${FILE_TYPE_ICON_PATH}/file_type_terraform.svg`,
  hcl: `${FILE_TYPE_ICON_PATH}/file_type_hashicorp.svg`,
  tsconfig: `${FILE_TYPE_ICON_PATH}/file_type_tsconfig.svg`,
  rs: `${FILE_TYPE_ICON_PATH}/file_type_rust.svg`,
  java: `${FILE_TYPE_ICON_PATH}/file_type_java.svg`,
  kt: `${FILE_TYPE_ICON_PATH}/file_type_kotlin.svg`,
  kts: `${FILE_TYPE_ICON_PATH}/file_type_kotlin.svg`,
  html: `${FILE_TYPE_ICON_PATH}/file_type_html.svg`,
  htm: `${FILE_TYPE_ICON_PATH}/file_type_html.svg`,
  css: `${FILE_TYPE_ICON_PATH}/file_type_css.svg`,
  scss: `${FILE_TYPE_ICON_PATH}/file_type_scss.svg`,
  sass: `${FILE_TYPE_ICON_PATH}/file_type_sass.svg`,
  less: `${FILE_TYPE_ICON_PATH}/file_type_less.svg`,
  ex: `${FILE_TYPE_ICON_PATH}/file_type_elixir.svg`,
  exs: `${FILE_TYPE_ICON_PATH}/file_type_elixir.svg`,
  heex: `${FILE_TYPE_ICON_PATH}/file_type_elixir.svg`,
  eex: `${FILE_TYPE_ICON_PATH}/file_type_elixir.svg`,
  erl: `${FILE_TYPE_ICON_PATH}/file_type_erlang.svg`,
  hrl: `${FILE_TYPE_ICON_PATH}/file_type_erlang.svg`,
  rb: `${FILE_TYPE_ICON_PATH}/file_type_ruby.svg`,
  gitignore: `${FILE_TYPE_ICON_PATH}/file_type_git.svg`,
  gitattributes: `${FILE_TYPE_ICON_PATH}/file_type_git.svg`,
  gitmodules: `${FILE_TYPE_ICON_PATH}/file_type_git.svg`,
  xml: `${FILE_TYPE_ICON_PATH}/file_type_xml.svg`,
  proto: `${FILE_TYPE_ICON_PATH}/file_type_protobuf.svg`,
  graphql: `${FILE_TYPE_ICON_PATH}/file_type_graphql.svg`,
  gql: `${FILE_TYPE_ICON_PATH}/file_type_graphql.svg`,
  c: `${FILE_TYPE_ICON_PATH}/file_type_c.svg`,
  h: `${FILE_TYPE_ICON_PATH}/file_type_c.svg`,
  cpp: `${FILE_TYPE_ICON_PATH}/file_type_cpp.svg`,
  cc: `${FILE_TYPE_ICON_PATH}/file_type_cpp.svg`,
  cxx: `${FILE_TYPE_ICON_PATH}/file_type_cpp.svg`,
  hpp: `${FILE_TYPE_ICON_PATH}/file_type_cpp.svg`,
  cs: `${FILE_TYPE_ICON_PATH}/file_type_csharp.svg`,
  php: `${FILE_TYPE_ICON_PATH}/file_type_php.svg`,
  swift: `${FILE_TYPE_ICON_PATH}/file_type_swift.svg`,
  png: `${FILE_TYPE_ICON_PATH}/file_type_image.svg`,
  jpg: `${FILE_TYPE_ICON_PATH}/file_type_image.svg`,
  jpeg: `${FILE_TYPE_ICON_PATH}/file_type_image.svg`,
  gif: `${FILE_TYPE_ICON_PATH}/file_type_image.svg`,
  webp: `${FILE_TYPE_ICON_PATH}/file_type_image.svg`,
  ico: `${FILE_TYPE_ICON_PATH}/file_type_image.svg`,
  svg: `${FILE_TYPE_ICON_PATH}/file_type_svg.svg`,
  env: `${FILE_TYPE_ICON_PATH}/file_type_dotenv.svg`,
  ini: `${FILE_TYPE_ICON_PATH}/file_type_ini.svg`,
  cfg: `${FILE_TYPE_ICON_PATH}/file_type_ini.svg`,
  conf: `${FILE_TYPE_ICON_PATH}/file_type_ini.svg`,
  log: `${FILE_TYPE_ICON_PATH}/file_type_log.svg`,
  vue: `${FILE_TYPE_ICON_PATH}/file_type_vue.svg`,
  mdx: `${FILE_TYPE_ICON_PATH}/file_type_mdx.svg`,
  npm: `${FILE_TYPE_ICON_PATH}/file_type_npm.svg`,
  yarn: `${FILE_TYPE_ICON_PATH}/file_type_yarn.svg`,
  editorconfig: `${FILE_TYPE_ICON_PATH}/file_type_editorconfig.svg`,
  gradle: `${FILE_TYPE_ICON_PATH}/file_type_gradle.svg`,
  cmake: `${FILE_TYPE_ICON_PATH}/file_type_cmake.svg`,
  nix: `${FILE_TYPE_ICON_PATH}/file_type_nix.svg`,
  csv: `${FILE_TYPE_ICON_PATH}/file_type_csv.svg`,
  json5: `${FILE_TYPE_ICON_PATH}/file_type_json5.svg`,
  ps1: `${FILE_TYPE_ICON_PATH}/file_type_powershell.svg`,
  lisp: `${FILE_TYPE_ICON_PATH}/file_type_lisp.svg`,
  el: `${FILE_TYPE_ICON_PATH}/file_type_lisp.svg`,
  clj: `${FILE_TYPE_ICON_PATH}/file_type_clojure.svg`,
  cljs: `${FILE_TYPE_ICON_PATH}/file_type_clojure.svg`,
  scala: `${FILE_TYPE_ICON_PATH}/file_type_scala.svg`,
  hs: `${FILE_TYPE_ICON_PATH}/file_type_haskell.svg`,
  zig: `${FILE_TYPE_ICON_PATH}/file_type_zig.svg`,
  r: `${FILE_TYPE_ICON_PATH}/file_type_r.svg`,
  pl: `${FILE_TYPE_ICON_PATH}/file_type_perl.svg`,
  nginx: `${FILE_TYPE_ICON_PATH}/file_type_nginx.svg`,
  j2: `${FILE_TYPE_ICON_PATH}/file_type_jinja.svg`,
  jinja: `${FILE_TYPE_ICON_PATH}/file_type_jinja.svg`,
  vim: `${FILE_TYPE_ICON_PATH}/file_type_vim.svg`,
  pdf: `${FILE_TYPE_ICON_PATH}/file_type_pdf.svg`,
  zip: `${FILE_TYPE_ICON_PATH}/file_type_zip.svg`,
  tar: `${FILE_TYPE_ICON_PATH}/file_type_zip.svg`,
  gz: `${FILE_TYPE_ICON_PATH}/file_type_zip.svg`,
  tgz: `${FILE_TYPE_ICON_PATH}/file_type_zip.svg`,
  ttf: `${FILE_TYPE_ICON_PATH}/file_type_font.svg`,
  otf: `${FILE_TYPE_ICON_PATH}/file_type_font.svg`,
  woff: `${FILE_TYPE_ICON_PATH}/file_type_font.svg`,
  woff2: `${FILE_TYPE_ICON_PATH}/file_type_font.svg`,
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
        // an extension with no icon: neutral, not a status
        color: theme.colors['text-xlight'],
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
