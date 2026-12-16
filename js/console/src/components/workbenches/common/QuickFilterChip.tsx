import { Chip } from '@pluralsh/design-system'
import { ComponentProps } from 'react'
import { useTheme } from 'styled-components'

// one of a row of quick filters over a list, each with how many items it holds
export function QuickFilterChip({
  label,
  active,
  count,
  severity,
  onClick,
}: {
  label: string
  active: boolean
  count: number
  severity: NonNullable<ComponentProps<typeof Chip>['severity']>
  onClick: () => void
}) {
  const theme = useTheme()
  const hasItems = count > 0

  return (
    <Chip
      size="small"
      severity={severity}
      clickable={hasItems}
      $active={active}
      inactive={!hasItems}
      onClick={hasItems ? onClick : undefined}
      css={{
        borderRadius: theme.borderRadiuses.medium,
        backgroundColor: active ? theme.colors['fill-two-selected'] : undefined,
        height: 'fit-content',
      }}
    >
      <span css={{ textTransform: 'capitalize' }}>
        {label} ({count})
      </span>
    </Chip>
  )
}
