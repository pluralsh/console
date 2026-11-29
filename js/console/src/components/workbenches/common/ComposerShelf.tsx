import { SimpleAccordion } from 'components/ai/chatbot/multithread/MultiThreadViewerMessage'
import { Body2P } from 'components/utils/typography/Text'
import { ReactNode } from 'react'
import styled, { useTheme } from 'styled-components'

// A panel docked on top of a composer, drawn as just a border on the thread's own background. It runs on under the
// composer's rounded top corners, so the composer has to be positioned to paint over it. Shelves stacked on top of
// each other step inward past the corner radius, so each one's open bottom sits on the straight edge of the one below.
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
    marginInline: theme.spacing.medium,
    paddingBottom: theme.spacing.xsmall,
  },
  '&:has(+ & + &)': { marginInline: theme.spacing.xlarge },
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
          '.icon': { width: 10, color: theme.colors['icon-xlight'] },
        }}
        trigger={
          <ShelfHeaderSC>
            <Body2P $color="text-primary-disabled">{title}</Body2P>
            {aside && <Body2P $color="text-primary-disabled">{aside}</Body2P>}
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
