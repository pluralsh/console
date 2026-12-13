import { DocumentIcon, EmptyState } from '@pluralsh/design-system'
import dayjs from 'dayjs'
import relativeTime from 'dayjs/plugin/relativeTime'
import styled from 'styled-components'
import { DevboxPlan } from './devboxPlans'

dayjs.extend(relativeTime)

/** The thread's plans, newest first; a pick opens in the main view. */
export function DevboxPlansTab({
  plans,
  selected,
  onSelect,
}: {
  plans: DevboxPlan[]
  selected: Nullable<string>
  onSelect: (path: string) => void
}) {
  if (plans.length === 0)
    return (
      <EmptyState
        message="No plans yet"
        description="Plans an agent writes in this thread show up here."
      />
    )

  return (
    <ListSC role="listbox">
      {plans.map((plan) => (
        <RowSC
          key={plan.path}
          type="button"
          role="option"
          aria-selected={plan.path === selected}
          $selected={plan.path === selected}
          title={plan.path}
          onClick={() => onSelect(plan.path)}
        >
          <DocumentIcon
            size={14}
            css={{ flexShrink: 0 }}
          />
          <TitleSC>{plan.title}</TitleSC>
          {plan.updatedAt && <TimeSC>{dayjs(plan.updatedAt).fromNow()}</TimeSC>}
        </RowSC>
      ))}
    </ListSC>
  )
}

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  padding: theme.spacing.small,
}))

const RowSC = styled.button<{ $selected: boolean }>(({ theme, $selected }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.body2,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: `${theme.spacing.xsmall}px ${theme.spacing.small}px`,
  borderRadius: theme.borderRadiuses.medium,
  cursor: 'pointer',
  textAlign: 'left',
  color: theme.colors.text,
  backgroundColor: $selected
    ? theme.colors['fill-one-selected']
    : 'transparent',
  '&:hover': {
    backgroundColor: $selected
      ? theme.colors['fill-one-selected']
      : theme.colors['fill-zero-hover'],
  },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const TitleSC = styled.span({
  flex: 1,
  minWidth: 0,
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
})

const TimeSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  flexShrink: 0,
}))
