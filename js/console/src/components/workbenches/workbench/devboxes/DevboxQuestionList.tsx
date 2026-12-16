import { ComponentProps, ReactNode, useRef } from 'react'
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
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.default,
  backgroundColor: theme.colors['fill-one'],
  overflow: 'hidden',
}))

const RowSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  minWidth: 0,
  padding: `${theme.spacing.small} ${theme.spacing.medium}`,
  '& + &': { borderTop: theme.borders.default },
}))

// the question is a quiet label over its answer, one step down the type scale
const QuestionSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  overflowWrap: 'anywhere',
}))

const AnswerSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors.text,
  overflowWrap: 'anywhere',
}))

const PlaceholderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
  fontStyle: 'italic',
}))

const NotesSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-light'],
  overflowWrap: 'anywhere',
}))

export type Choice = { value: string; label: string }

// a, b, c, ...; past z the rows are numbered
export const choiceLetter = (i: number) =>
  i < 26 ? String.fromCharCode(97 + i) : `${i + 1}`

// the free text answer offered as the list's last lettered option
export type OtherChoice = {
  value: string
  on: boolean
  placeholder?: string
  // picking the row (a click, or focusing its input)
  onPick: (on: boolean) => void
  onChange: (value: string) => void
}

// a question's options, each a lettered row picked with a click: one at a time (single), or toggled (multi). The
// rows carry no border of their own; the picked one gets a tinted fill
export function ChoiceList({
  label,
  choices,
  picked,
  multi,
  onPick,
  other,
}: {
  label: string
  choices: Choice[]
  picked: string[]
  multi: boolean
  onPick: (value: string, on: boolean) => void
  other?: OtherChoice
}) {
  const otherInput = useRef<HTMLInputElement>(null)
  const role = multi ? 'checkbox' : 'radio'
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
            role={role}
            aria-checked={on}
            $on={on}
            onClick={() => onPick(c.value, multi ? !on : true)}
          >
            <LetterSC
              aria-hidden
              $on={on}
            >
              {choiceLetter(i)}
            </LetterSC>
            <span>{c.label}</span>
          </ChoiceSC>
        )
      })}
      {other && (
        <ChoiceSC
          as="div"
          $on={other.on}
          data-choice="other"
          onClick={() => {
            if (!other.on || multi) other.onPick(multi ? !other.on : true)
            otherInput.current?.focus()
          }}
        >
          <LetterSC
            aria-hidden
            $on={other.on}
          >
            {choiceLetter(choices.length)}
          </LetterSC>
          <OtherInputSC
            ref={otherInput}
            type="text"
            aria-label="Other"
            placeholder={other.placeholder ?? 'Other…'}
            value={other.value}
            onClick={(e) => e.stopPropagation()}
            onFocus={() => !other.on && other.onPick(true)}
            onChange={(e) => other.onChange(e.currentTarget.value)}
          />
        </ChoiceSC>
      )}
    </ChoicesSC>
  )
}

const ChoicesSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
}))

const ChoiceSC = styled.button<{ $on: boolean }>(({ theme, $on }) => ({
  ...theme.partials.text.body2,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  boxSizing: 'border-box',
  width: '100%',
  minHeight: 36,
  textAlign: 'left',
  padding: `${theme.spacing.xsmall} ${theme.spacing.small}`,
  border: 'none',
  borderRadius: theme.borderRadiuses.medium,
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
  // the Other row is a div holding an input, so it's marked while its input has focus
  '&:focus-visible, &:focus-within': {
    outline: `1px solid ${theme.colors['border-outline-focused']}`,
    outlineOffset: -1,
  },
}))

// the letter sits in a small square box, filled once its row is picked
const LetterSC = styled.span<{ $on: boolean }>(({ theme, $on }) => ({
  ...theme.partials.text.caption,
  flexShrink: 0,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  width: 20,
  height: 20,
  borderRadius: theme.borderRadiuses.medium,
  border: `1px solid ${
    $on ? theme.colors['action-primary'] : theme.colors['border-fill-two']
  }`,
  backgroundColor: $on ? theme.colors['action-primary'] : 'transparent',
  color: $on ? theme.colors['text-always-white'] : theme.colors['text-light'],
  lineHeight: 1,
}))

const OtherInputSC = styled.input(({ theme }) => ({
  ...theme.partials.text.body2,
  flex: 1,
  minWidth: 0,
  padding: 0,
  border: 'none',
  outline: 'none',
  background: 'transparent',
  color: theme.colors.text,
  '&::placeholder': { color: theme.colors['text-xlight'] },
}))
