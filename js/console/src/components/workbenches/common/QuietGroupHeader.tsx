import { ReactNode } from 'react'
import styled from 'styled-components'
import { PlusMinusSC } from './PlusMinus'

// A quiet section header, like the launch page's tools and webhooks: caption
// text with an optional icon and a count, and a +/- at the end to fold it.
// Sections divide with hairlines (`QuietGroupSC`) rather than fills.
export function QuietGroupHeader({
  label,
  count,
  icon,
  open,
  onToggle,
}: {
  label: string
  count?: number
  icon?: ReactNode
  open: boolean
  onToggle: () => void
}) {
  return (
    <HeaderSC
      type="button"
      aria-expanded={open}
      onClick={onToggle}
    >
      {icon && <IconSC>{icon}</IconSC>}
      <span>{label}</span>
      {count !== undefined && <span>{count}</span>}
      <PlusMinusSC
        $open={open}
        aria-hidden
        css={{ marginLeft: 'auto' }}
      />
    </HeaderSC>
  )
}

export const QuietGroupSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  '& + &': { borderTop: theme.borders.hairline },
}))

const HeaderSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.caption,
  alignItems: 'center',
  color: theme.colors['text-xlight'],
  cursor: 'pointer',
  display: 'flex',
  gap: theme.spacing.xsmall,
  padding: `${theme.spacing.small} ${theme.spacing.small} ${theme.spacing.xsmall} ${theme.spacing.medium}`,
  '&:hover': { color: theme.colors['text-light'] },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const IconSC = styled.span({
  display: 'flex',
  flexShrink: 0,
  '& svg': { height: 12, width: 12 },
})
