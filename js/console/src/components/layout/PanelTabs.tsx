import styled from 'styled-components'

// The tab strip in a side panel's header, as the devbox and workbench panels
// use. Tabs show just their icon, except the selected one, which also carries
// its name.
export const PanelTabStripSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  flex: 1,
  minWidth: 0,
  overflowX: 'auto',
}))

// matches the job panel's sub-tabs; only the selected one carries its name
export const PanelTabSC = styled.button<{ $selected: boolean }>(
  ({ theme, $selected }) => {
    const selectedFill =
      theme.mode === 'light'
        ? theme.colors.grey[50]
        : theme.colors['fill-one-selected']
    return {
      ...theme.partials.reset.button,
      ...theme.partials.text.caption,
      display: 'inline-flex',
      alignItems: 'center',
      gap: theme.spacing.xsmall,
      flexShrink: 0,
      height: 28,
      minWidth: 28,
      justifyContent: 'center',
      padding: `0 ${$selected ? theme.spacing.small : 0}`,
      borderRadius: theme.borderRadiuses.medium,
      cursor: 'pointer',
      color: $selected ? theme.colors.text : theme.colors['icon-light'],
      backgroundColor: $selected ? selectedFill : 'transparent',
      boxShadow: $selected
        ? `inset 0 0 0 ${theme.borderWidths.default}px ${theme.colors.border}`
        : 'none',
      '&:hover': {
        backgroundColor: $selected
          ? selectedFill
          : theme.colors['fill-zero-hover'],
      },
      '&:focus-visible': { outline: theme.borders['outline-focused'] },
    }
  }
)
