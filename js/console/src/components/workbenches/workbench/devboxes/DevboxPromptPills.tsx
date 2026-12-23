import { ListBoxItem, Select } from '@pluralsh/design-system'
import { ChatOptionPill } from 'components/ai/chatbot/input/ChatInput'
import { ComponentProps, ReactNode, useState } from 'react'
import styled from 'styled-components'
import { AutonomyChoice } from './devboxAutonomy'

export function PillSelect({
  label,
  selectedKey,
  onSelect,
  trigger,
  title,
  showArrow = true,
  disabled = false,
  children,
}: {
  label: string
  selectedKey: Nullable<string>
  onSelect: (key: string) => void
  trigger: ReactNode
  title?: string
  showArrow?: boolean
  disabled?: boolean
  children: ComponentProps<typeof Select>['children']
}) {
  const [open, setOpen] = useState(false)
  return (
    <Select
      transparent
      label={label}
      isOpen={open && !disabled}
      onOpenChange={(next) => setOpen(next && !disabled)}
      width={280}
      placement="left"
      selectedKey={selectedKey ?? null}
      onSelectionChange={(key) => onSelect(`${key}`)}
      triggerButton={
        <ChatOptionPill
          isOpen={open}
          showArrow={showArrow && !disabled}
          disabled={disabled}
          aria-label={label}
          title={title ? `${label}: ${title}` : label}
          // compact, so a session's pills fit on one row beside the side panel
          condensed
          css={{ height: 28, maxWidth: 220 }}
        >
          {trigger}
        </ChatOptionPill>
      }
    >
      {children}
    </Select>
  )
}

export function AutonomyPillSelect({
  levels,
  value,
  onSelect,
  disabled,
}: {
  levels: AutonomyChoice[]
  value: Nullable<string>
  onSelect: (value: string) => void
  disabled?: boolean
}) {
  const current = levels.find((c) => c.value === value)
  return (
    <PillSelect
      label="Autonomy"
      selectedKey={value}
      onSelect={onSelect}
      disabled={disabled}
      showArrow={false}
      title={current?.label}
      trigger={
        <>
          <AutonomyBars
            level={levels.findIndex((c) => c.value === value)}
            total={levels.length}
          />
          {/* the level itself; the bars and the title say it's autonomy */}
          {current?.label ?? 'Autonomy'}
        </>
      }
    >
      {levels.map((c, i) => (
        <ListBoxItem
          key={c.value}
          label={c.menuLabel ?? c.label}
          leftContent={
            <AutonomyBars
              level={i}
              total={levels.length}
            />
          }
          disabled={!!c.unavailable}
          description={c.unavailable ?? c.description}
        />
      ))}
    </PillSelect>
  )
}

// one bar per level: bars up to the current level are orange, the rest grey
function AutonomyBars({ level, total }: { level: number; total: number }) {
  return (
    <BarsSC aria-hidden>
      {Array.from({ length: total }, (_, i) => (
        <BarSC
          key={i}
          $filled={i <= level}
        />
      ))}
    </BarsSC>
  )
}

const BAR_WIDTH = 4
const BAR_GAP = 2

const BarsSC = styled.span({
  display: 'inline-flex',
  alignItems: 'center',
  gap: BAR_GAP,
  flexShrink: 0,
})

const BarSC = styled.span<{ $filled: boolean }>(({ theme, $filled }) => ({
  width: BAR_WIDTH,
  height: 12,
  borderRadius: 1,
  backgroundColor: $filled
    ? theme.colors.orange[400]
    : theme.colors['border-input'],
}))
