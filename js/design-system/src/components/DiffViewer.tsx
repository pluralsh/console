import ReactDiffViewer, {
  computeStyles,
  DiffMethod,
  type ReactDiffViewerProps,
  type ReactDiffViewerStyles,
  type ReactDiffViewerStylesOverride,
} from 'react-diff-viewer-continued'
import { merge } from 'lodash-es'
import { type DefaultTheme, useTheme } from 'styled-components'

import Card, { type CardProps } from './Card'
import WrapWithIf from './WrapWithIf'
import { getDiffViewerColors } from './diffViewerColors'

export { DiffMethod }
export type { ReactDiffViewerProps }

export type DiffViewerProps = Omit<
  ReactDiffViewerProps,
  'leftTitle' | 'rightTitle'
> & {
  asCard?: boolean
  cardProps?: CardProps
}

// react-diff-viewer-continued computes its styles per viewer: each one creates
// its own emotion instance and serializes and injects its whole stylesheet (39
// rules), never removed. A page of diffs (a devbox transcript full of file
// edits) took seconds to mount, and more every time. They depend only on the
// theme and overrides, so here they're computed once for every viewer sharing
// them.

const computedStyles = new WeakMap<
  ReactDiffViewerStylesOverride,
  Map<string, ReactDiffViewerStyles>
>()

function sharedComputeStyles(
  override: ReactDiffViewerStylesOverride,
  useDarkTheme = false,
  nonce = ''
): ReactDiffViewerStyles {
  let byMode = computedStyles.get(override)
  if (!byMode) computedStyles.set(override, (byMode = new Map()))
  const key = `${useDarkTheme}:${nonce}`
  let styles = byMode.get(key)
  if (!styles)
    byMode.set(key, (styles = computeStyles(override, useDarkTheme, nonce)))
  return styles
}

// the library's per-instance memo, swapped for the shared cache (it's an
// instance field, set in the constructor, which this runs after)
class SharedStylesDiffViewer extends ReactDiffViewer {
  constructor(props: ReactDiffViewerProps) {
    super(props)
    ;(
      this as unknown as { computeStyles: typeof sharedComputeStyles }
    ).computeStyles = sharedComputeStyles
  }
}

// the overrides for a theme (and caller overrides), one object for every
// viewer, so they share computed styles
const NO_OVERRIDES = {}
const mergedStylesCache = new WeakMap<
  DefaultTheme,
  WeakMap<object, ReactDiffViewerStylesOverride>
>()

function mergedStylesFor(
  theme: DefaultTheme,
  styles: Nullable<ReactDiffViewerStylesOverride>
): ReactDiffViewerStylesOverride {
  const key = styles ?? NO_OVERRIDES
  let byStyles = mergedStylesCache.get(theme)
  if (!byStyles) mergedStylesCache.set(theme, (byStyles = new WeakMap()))
  let merged = byStyles.get(key)
  if (!merged) byStyles.set(key, (merged = mergeStyles(theme, styles)))
  return merged
}

export function DiffViewer({
  styles,
  asCard = true,
  cardProps,
  hideSummary = true,
  ...props
}: DiffViewerProps) {
  const theme = useTheme()
  const mergedStyles = mergedStylesFor(theme, styles)

  return (
    <WrapWithIf
      condition={asCard}
      wrapper={
        <Card
          {...cardProps}
          css={{
            display: 'flex',
            flexDirection: 'column',
            maxHeight: '100%',
            overflow: 'auto',
            ...cardProps?.css,
          }}
        />
      }
    >
      <SharedStylesDiffViewer
        useDarkTheme={theme.mode === 'dark'}
        styles={mergedStyles}
        hideSummary={hideSummary}
        {...props}
      />
    </WrapWithIf>
  )
}

function mergeStyles(
  theme: DefaultTheme,
  styles: Nullable<ReactDiffViewerStylesOverride>
): ReactDiffViewerStylesOverride {
  const diff = getDiffViewerColors(theme)

  return merge(
    {
      content: {
        width: '100%',
        overflow: 'visible',
      },
      line: { ...theme.partials.text.code },
      gutter: {
        '&& pre': {
          opacity: 1,
          color: theme.colors['text-xlight'],
          ...theme.partials.text.mono,
        },
        minWidth: 'fit-content',
        paddingLeft: theme.spacing.medium,
        paddingRight: theme.spacing.large,
        wordBreak: 'normal',
      },
      marker: {
        '& pre': theme.partials.text.mono,
        // the library labels its line classes; color the +/- so they carry
        // the change as well as the background tint
        '&[class*="-diff-removed"] pre': { color: diff.removedMarker },
        '&[class*="-diff-added"] pre': { color: diff.addedMarker },
      },
      codeFold: { '& a': { color: theme.colors['text-xlight'] } },
      codeFoldContent: { color: theme.colors['text-xlight'] },
      contentText: {
        paddingRight: theme.spacing.medium,
        lineBreak: 'auto',
        ...theme.partials.text.mono,
      },
      emptyLine: { backgroundColor: 'transparent' },
      diffContainer: { wordBreak: 'break-word', tabSize: 2, minWidth: 0 },
      variables: {
        [theme.mode]: {
          diffViewerBackground: 'transparent',
          gutterBackground: 'transparent',
          codeFoldGutterBackground: 'transparent',
          diffViewerColor: diff.text,
          removedBackground: diff.removedLine,
          removedGutterBackground: diff.removedLine,
          removedColor: diff.text,
          wordRemovedBackground: diff.removedWord,
          addedBackground: diff.addedLine,
          addedGutterBackground: diff.addedLine,
          addedColor: diff.text,
          wordAddedBackground: diff.addedWord,
        },
      },
    },
    styles
  )
}

export default DiffViewer
