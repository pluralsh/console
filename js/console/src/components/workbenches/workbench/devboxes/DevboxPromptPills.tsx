import { ListBoxItem, Select } from '@pluralsh/design-system'
import { ChatOptionPill } from 'components/ai/chatbot/input/ChatInput'
import { ComponentProps, ReactNode, useState } from 'react'
import styled from 'styled-components'
import { AutonomyChoice, FULL_AUTONOMY } from './devboxAutonomy'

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
  const level = levels.findIndex((c) => c.value === value)
  return (
    <PillSelect
      label="Autonomy"
      selectedKey={value}
      onSelect={onSelect}
      disabled={disabled}
      showArrow={false}
      title={levels[level]?.label}
      trigger={
        <>
          <AutonomyBars
            level={level}
            of={levels.length}
          />
          <AutonomyLabelSC $risky={value === FULL_AUTONOMY}>
            {levels[level]?.label ?? 'Autonomy'}
          </AutonomyLabelSC>
        </>
      }
    >
      {levels.map((c, i) => (
        <ListBoxItem
          key={c.value}
          label={c.label}
          leftContent={
            <AutonomyBars
              level={i}
              of={levels.length}
            />
          }
          disabled={!!c.unavailable}
          description={c.unavailable ?? c.description}
        />
      ))}
    </PillSelect>
  )
}

// a bar per level, filled up to the current one; every bar filled is full
// autonomy, which runs unchecked and so turns red
function AutonomyBars({ level, of }: { level: number; of: number }) {
  return (
    <BarsSC aria-hidden>
      {Array.from({ length: of }, (_, i) => (
        <BarSC
          key={i}
          $filled={i <= level}
          $risky={level === of - 1}
        />
      ))}
    </BarsSC>
  )
}

const BarsSC = styled.span({
  display: 'inline-flex',
  alignItems: 'center',
  gap: 2,
  flexShrink: 0,
})

const BarSC = styled.span<{ $filled: boolean; $risky: boolean }>(
  ({ theme, $filled, $risky }) => ({
    width: 4,
    height: 12,
    borderRadius: 1,
    backgroundColor: !$filled
      ? theme.colors['fill-three']
      : $risky
        ? theme.colors['icon-danger']
        : theme.colors.orange[400],
  })
)

const AutonomyLabelSC = styled.span<{ $risky: boolean }>(
  ({ theme, $risky }) => ({
    color: $risky ? theme.colors['text-danger-light'] : undefined,
  })
)
