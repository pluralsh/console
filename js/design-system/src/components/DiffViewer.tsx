import { useMemo } from 'react'
import ReactDiffViewer, {
  DiffMethod,
  type ReactDiffViewerProps,
} from 'react-diff-viewer-continued'
import { merge } from 'lodash-es'
import { useTheme } from 'styled-components'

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

export function DiffViewer({
  styles,
  asCard = true,
  cardProps,
  hideSummary = true,
  ...props
}: DiffViewerProps) {
  const theme = useTheme()

  const mergedStyles = useMemo(() => {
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
  }, [styles, theme])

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
      <ReactDiffViewer
        useDarkTheme={theme.mode === 'dark'}
        styles={mergedStyles}
        hideSummary={hideSummary}
        {...props}
      />
    </WrapWithIf>
  )
}

export default DiffViewer
