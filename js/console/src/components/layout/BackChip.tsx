import { Chip, Flex, ReturnIcon } from '@pluralsh/design-system'
import { TRUNCATE } from 'components/utils/truncate'
import { ReactElement } from 'react'

// The way back to where a page was opened from, named by its destination.
export function BackChip({
  icon,
  label,
  onClick,
}: {
  icon?: ReactElement
  label: string
  // when it isn't inside a link
  onClick?: () => void
}) {
  return (
    <Chip
      clickable
      size="small"
      fillLevel={2}
      icon={<ReturnIcon size={12} />}
      onClick={onClick}
      aria-label={onClick && `Back to ${label}`}
      // the label gives way, not what's beside the chip
      css={{
        minWidth: 0,
        '.icon': { flexShrink: 0 },
        '.children': { minWidth: 0 },
      }}
    >
      <Flex
        align="center"
        gap="xsmall"
        minWidth={0}
      >
        {icon}
        <span css={{ ...TRUNCATE, minWidth: 0 }}>{label}</span>
      </Flex>
    </Chip>
  )
}
