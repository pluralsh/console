import { ComponentProps, ReactNode } from 'react'
import styled from 'styled-components'

export type AnsweredQuestion = {
  question: string
  // what was picked or typed, in order; `other` marks free text that isn't an option
  answers: { label: string; other?: boolean }[]
  notes?: string
  // shown in place of an answer when there's none, eg "Awaiting answer"
  placeholder?: string
}

// questions the agent asked, each with its answer under it as plain text
export function AnsweredQuestions({
  questions,
  footer,
  ...props
}: {
  questions: AnsweredQuestion[]
  footer?: ReactNode
} & Omit<ComponentProps<'div'>, 'ref'>) {
  return (
    <ListSC {...props}>
      {questions.map(({ question, answers, notes, placeholder }, i) => (
        <RowSC
          key={i}
          data-question
        >
          <QuestionSC>{question}</QuestionSC>
          {answers.length ? (
            <AnswerSC>
              {answers.map(({ label, other }, j) => (
                <span key={j}>
                  {j > 0 && ', '}
                  <span data-answer={other ? 'other' : 'option'}>{label}</span>
                </span>
              ))}
            </AnswerSC>
          ) : placeholder ? (
            <PlaceholderSC>{placeholder}</PlaceholderSC>
          ) : null}
          {notes && <NotesSC>{notes}</NotesSC>}
        </RowSC>
      ))}
      {footer && <RowSC>{footer}</RowSC>}
    </ListSC>
  )
}

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  padding: `0 ${theme.spacing.medium}px`,
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.default,
}))

const RowSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  minWidth: 0,
  padding: `${theme.spacing.small}px 0`,
  '& + &': { borderTop: theme.borders.default },
}))

const QuestionSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
}))

const AnswerSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body1,
  color: theme.colors.text,
  overflowWrap: 'anywhere',
}))

const PlaceholderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
  fontStyle: 'italic',
}))

const NotesSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-light'],
  overflowWrap: 'anywhere',
}))

export type Choice = { value: string; label: string }

const letter = (i: number) =>
  i < 26 ? String.fromCharCode(65 + i) : `${i + 1}`

// a question's options, each a lettered row picked with a click: one at a time (single), or toggled (multi)
export function ChoiceList({
  label,
  choices,
  picked,
  multi,
  onPick,
}: {
  label: string
  choices: Choice[]
  picked: string[]
  multi: boolean
  onPick: (value: string, on: boolean) => void
}) {
  return (
    <ChoicesSC
      role={multi ? 'group' : 'radiogroup'}
      aria-label={label}
    >
      {choices.map((c, i) => {
        const on = picked.includes(c.value)
        return (
          <ChoiceSC
            key={c.value}
            type="button"
            role={multi ? 'checkbox' : 'radio'}
            aria-checked={on}
            $on={on}
            onClick={() => onPick(c.value, multi ? !on : true)}
          >
            <LetterSC
              aria-hidden
              $on={on}
              $multi={multi}
            >
              {letter(i)}
            </LetterSC>
            <span>{c.label}</span>
          </ChoiceSC>
        )
      })}
    </ChoicesSC>
  )
}

const ChoicesSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
}))

const ChoiceSC = styled.button<{ $on: boolean }>(({ theme, $on }) => ({
  ...theme.partials.text.body2,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  width: '100%',
  textAlign: 'left',
  padding: `${theme.spacing.xsmall}px ${theme.spacing.small}px`,
  borderRadius: theme.borderRadiuses.medium,
  border: `1px solid ${
    $on ? theme.colors['border-outline-focused'] : theme.colors.border
  }`,
  backgroundColor: $on ? theme.colors['fill-one-selected'] : 'transparent',
  color: $on ? theme.colors.text : theme.colors['text-light'],
  cursor: 'pointer',
  overflowWrap: 'anywhere',
  '&:hover': {
    backgroundColor: $on
      ? theme.colors['fill-one-selected']
      : theme.colors['fill-one-hover'],
    color: theme.colors.text,
  },
  '&:focus-visible': {
    outline: 'none',
    border: `1px solid ${theme.colors['border-outline-focused']}`,
  },
}))

const LetterSC = styled.span<{ $on: boolean; $multi: boolean }>(
  ({ theme, $on, $multi }) => ({
    ...theme.partials.text.caption,
    flexShrink: 0,
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    width: 20,
    height: 20,
    // a multi-select's letters are square, like checkboxes; a single choice's round, like radios
    borderRadius: $multi ? theme.borderRadiuses.medium : '50%',
    border: `1px solid ${
      $on ? theme.colors['action-primary'] : theme.colors.border
    }`,
    backgroundColor: $on ? theme.colors['action-primary'] : 'transparent',
    color: $on
      ? theme.colors['text-always-white']
      : theme.colors['text-xlight'],
  })
)
