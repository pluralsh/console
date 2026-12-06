import { SimpleAccordion } from 'components/ai/chatbot/multithread/MultiThreadViewerMessage'
import { CaptionP } from 'components/utils/typography/Text'
import { ReactNode } from 'react'
import styled, { useTheme } from 'styled-components'

// A panel docked on top of a composer, in caption-size text so it reads as secondary to the composer's, drawn as
// just a border on the thread's own background. It runs on under the composer's top edge, so the composer has to be
// positioned to paint over it, and the composer's top corners are squared off (mark its bordered surface with
// `data-composer-surface` when it's nested) so the two read as one control instead of the shelf's border showing
// outside a rounded corner. Stacked shelves keep the composer's width: only the top one rounds its corners, and each
// one below draws its top border as the divider from the one above.
export const ComposerShelfSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
  backgroundColor: 'transparent',
  border: theme.borders.input,
  borderBottom: 'none',
  borderRadius: `${theme.borderRadiuses.large}px ${theme.borderRadiuses.large}px 0 0`,
  marginBottom: -theme.borderRadiuses.large,
  padding: `${theme.spacing.xsmall} 0 calc(${theme.spacing.small} + ${theme.borderRadiuses.large}px)`,
  '&:has(+ &)': {
    marginBottom: 0,
    paddingBottom: theme.spacing.xsmall,
  },
  '& + &': { borderRadius: 0 },
  '& + :not(&), & + :not(&) [data-composer-surface]': {
    borderTopLeftRadius: 0,
    borderTopRightRadius: 0,
  },
}))

export function ComposerShelf({
  title,
  aside,
  defaultOpen = true,
  banner,
  children,
}: {
  title: ReactNode
  aside?: ReactNode
  defaultOpen?: boolean
  banner?: ReactNode
  children: ReactNode
}) {
  const theme = useTheme()
  return (
    <ComposerShelfSC>
      {banner}
      <SimpleAccordion
        defaultOpen={defaultOpen}
        caret="right"
        triggerWrapperStyles={{
          width: '100%',
          paddingRight: theme.spacing.medium,
          '.icon': { width: 10, color: theme.colors['icon-light'] },
        }}
        trigger={
          <ShelfHeaderSC>
            <CaptionP $color="text-light">{title}</CaptionP>
            {aside && <CaptionP $color="text-xlight">{aside}</CaptionP>}
          </ShelfHeaderSC>
        }
      >
        {children}
      </SimpleAccordion>
    </ComposerShelfSC>
  )
}

const ShelfHeaderSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: theme.spacing.medium,
  width: '100%',
  minWidth: 0,
  padding: `0 ${theme.spacing.medium}`,
}))
