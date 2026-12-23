import {
  Checkbox,
  Chip,
  InlineCode,
  Radio,
  RadioGroup,
} from '@pluralsh/design-system'
import { ComponentProps, Fragment, ReactNode, useRef } from 'react'
import styled from 'styled-components'

// a code span: text between two equal runs of backticks, on one line
const CODE_SPAN = /(?<!`)(`+)(?!`)([^\n]*?[^`\n])\1(?!`)/g

// agents write markdown code spans in their questions and options; only those are rendered, the rest stays as written
export function TextWithCode({ text }: { text: string }) {
  const parts: ReactNode[] = []
  let end = 0
  for (const match of text.matchAll(CODE_SPAN)) {
    parts.push(
      text.slice(end, match.index),
      <InlineCode>{match[2].trim()}</InlineCode>
    )
    end = match.index + match[0].length
  }
  parts.push(text.slice(end))
  return parts.map((part, i) => <Fragment key={i}>{part}</Fragment>)
}

// agents mark the option they recommend with "(Recommended)" in its label; it's shown as a tag next to it instead
export const RECOMMENDED = /\s*\(recommended\)\s*/i

const withoutRecommended = (label: string) =>
  label.replace(RECOMMENDED, ' ').trim() || label

// typed text is shown as written: only an option's label carries the tag
const answerText = ({ label, other }: AnsweredQuestion['answers'][number]) =>
  other ? label : withoutRecommended(label)

export type AnsweredQuestion = {
  question: string
  // what was picked or typed, in order; `other` marks free text that isn't an option
  answers: { label: string; other?: boolean }[]
  notes?: string
  // shown in place of an answer when there's none, eg "Awaiting answer"
  placeholder?: string
}

// questions the agent asked, each with its answer under it; several answers are listed one to a line
export function AnsweredQuestions({
  heading,
  questions,
  ...props
}: {
  // who answered, eg "You answered", shown above the first answer
  heading?: string
  questions: AnsweredQuestion[]
} & Omit<ComponentProps<'div'>, 'ref'>) {
  // a reply can read like a question and a question like a statement, so both are labeled, once per card
  const firstAnswered = questions.findIndex((q) => q.answers.length > 0)
  return (
    <ListSC {...props}>
      {questions.map(({ question, answers, notes, placeholder }, i) => (
        <RowSC
          key={i}
          data-question
        >
          {i === 0 && <LabelSC>Agent asked</LabelSC>}
          <QuestionSC>
            <TextWithCode text={question} />
          </QuestionSC>
          {heading && i === firstAnswered && (
            <LabelSC $answer>{heading}</LabelSC>
          )}
          {answers.length > 1 ? (
            <AnswersSC>
              {answers.map((answer, j) => (
                <li
                  key={j}
                  data-answer={answer.other ? 'other' : 'option'}
                >
                  <TextWithCode text={answerText(answer)} />
                </li>
              ))}
            </AnswersSC>
          ) : answers.length ? (
            <AnswerSC data-answer={answers[0].other ? 'other' : 'option'}>
              <TextWithCode text={answerText(answers[0])} />
            </AnswerSC>
          ) : placeholder ? (
            <PlaceholderSC>{placeholder}</PlaceholderSC>
          ) : null}
          {notes && (
            <NotesSC>
              <TextWithCode text={notes} />
            </NotesSC>
          )}
        </RowSC>
      ))}
    </ListSC>
  )
}

// a code span's box is taller than the text styles' own line heights, and would cover the line above
export const CODE_LINE_HEIGHT = '22px'

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.default,
  backgroundColor: theme.colors['fill-one'],
  overflow: 'hidden',
}))

const LabelSC = styled.div<{ $answer?: boolean }>(({ theme, $answer }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  ...($answer ? { marginTop: theme.spacing.xsmall } : {}),
}))

const RowSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  minWidth: 0,
  padding: `${theme.spacing.small} ${theme.spacing.medium}`,
  '& + &': { borderTop: theme.borders.default },
}))

const QuestionSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  lineHeight: CODE_LINE_HEIGHT,
  color: theme.colors.text,
  overflowWrap: 'anywhere',
}))

const AnswerSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  lineHeight: CODE_LINE_HEIGHT,
  color: theme.colors['text-light'],
  overflowWrap: 'anywhere',
}))

const AnswersSC = styled(AnswerSC).attrs({ as: 'ul' })(({ theme }) => ({
  margin: 0,
  paddingLeft: theme.spacing.medium,
  listStyle: 'disc',
}))

const PlaceholderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors['text-xlight'],
  fontStyle: 'italic',
}))

const NotesSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  lineHeight: CODE_LINE_HEIGHT,
  color: theme.colors['text-xlight'],
  overflowWrap: 'anywhere',
}))

export type Choice = {
  value: string
  label: string
  // what picking it means, in a sentence or so
  description?: string
}

// the free text answer offered as the list's last option
export type OtherChoice = {
  value: string
  on: boolean
  // picking the row, with its control or by clicking its input
  onPick: (on: boolean) => void
  onChange: (value: string) => void
}

// the Other row's value in the radio group, unlike any option an agent would send
const OTHER = '__other__'
const OTHER_LABEL = 'Something else'

// a question's options: radios when one can be picked, checkboxes when any number can. The rows carry no border of
// their own; the picked one gets a tinted fill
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
  // a click on Other's control moves on to its input; arrowing to it doesn't, so the arrow keys keep working
  const byPointer = useRef(false)
  const pickOther = (on: boolean) => {
    other?.onPick(on)
    if (on && byPointer.current) otherInput.current?.focus()
  }

  const rows = (
    <>
      {choices.map((c) => {
        const on = picked.includes(c.value)
        const text = (
          <ChoiceTextSC>
            <TextWithCode text={withoutRecommended(c.label)} />
            {RECOMMENDED.test(c.label) && (
              <>
                {' '}
                <RecommendedSC
                  size="small"
                  severity="info"
                >
                  Recommended
                </RecommendedSC>
              </>
            )}
            {c.description && (
              <ChoiceDescriptionSC>
                <TextWithCode text={c.description} />
              </ChoiceDescriptionSC>
            )}
          </ChoiceTextSC>
        )
        return (
          <ChoiceSC
            key={c.value}
            $on={on}
          >
            {multi ? (
              <Checkbox
                small
                checked={on}
                onChange={(e) => onPick(c.value, e.target.checked)}
              >
                {text}
              </Checkbox>
            ) : (
              <Radio
                small
                value={c.value}
              >
                {text}
              </Radio>
            )}
          </ChoiceSC>
        )
      })}
      {other && (
        <ChoiceSC
          $on={other.on}
          $other
          data-choice="other"
          onPointerDown={() => {
            byPointer.current = true
          }}
          onKeyDown={() => {
            byPointer.current = false
          }}
        >
          {multi ? (
            <Checkbox
              small
              checked={other.on}
              onChange={(e) => pickOther(e.target.checked)}
            >
              <HiddenSC>{OTHER_LABEL}</HiddenSC>
            </Checkbox>
          ) : (
            <Radio
              small
              value={OTHER}
            >
              <HiddenSC>{OTHER_LABEL}</HiddenSC>
            </Radio>
          )}
          <OtherInputSC
            ref={otherInput}
            type="text"
            aria-label={OTHER_LABEL}
            placeholder={OTHER_LABEL}
            value={other.value}
            onClick={() => !other.on && other.onPick(true)}
            onChange={(e) => other.onChange(e.currentTarget.value)}
          />
        </ChoiceSC>
      )}
    </>
  )

  return multi ? (
    <ChoicesSC
      role="group"
      aria-label={label}
    >
      {rows}
    </ChoicesSC>
  ) : (
    <RadioGroup
      aria-label={label}
      value={other?.on ? OTHER : (picked[0] ?? null)}
      onChange={(v) => (v === OTHER ? pickOther(true) : onPick(v, true))}
    >
      <ChoicesSC>{rows}</ChoicesSC>
    </RadioGroup>
  )
}

const ChoicesSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxxsmall,
}))

const ChoiceSC = styled.div<{ $on: boolean; $other?: boolean }>(
  ({ theme, $on, $other }) => ({
    display: 'flex',
    alignItems: 'center',
    boxSizing: 'border-box',
    minHeight: 36,
    borderRadius: theme.borderRadiuses.medium,
    backgroundColor: $on ? theme.colors['fill-one-selected'] : 'transparent',
    '&:hover': {
      backgroundColor: $on
        ? theme.colors['fill-one-selected']
        : theme.colors['fill-one-hover'],
    },
    // the control's label fills the row, so a click anywhere on it picks the option
    '& > label': {
      // react-aria hides the control's input with position: absolute, which is placed against this
      position: 'relative',
      flex: $other ? 'none' : 1,
      minWidth: 0,
      padding: `${theme.spacing.xsmall} ${theme.spacing.small}`,
      // an option can run over several lines, so its control lines up with the first one
      ...($other
        ? { gap: 0 }
        : { alignItems: 'flex-start', '.box': { marginTop: 3 } }),
    },
    // the input draws no outline of its own
    '&:has(input[type="text"]:focus-visible)': {
      outline: `1px solid ${theme.colors['border-outline-focused']}`,
      outlineOffset: -1,
    },
  })
)

const ChoiceTextSC = styled.span({
  lineHeight: CODE_LINE_HEIGHT,
  overflowWrap: 'anywhere',
})

const ChoiceDescriptionSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'block',
  lineHeight: '18px',
  color: theme.colors['text-xlight'],
}))

const RecommendedSC = styled(Chip)(({ theme }) => ({
  marginLeft: theme.spacing.xxsmall,
  verticalAlign: 'middle',
}))

// the Other control's name for screen readers; its input shows it to everyone else
const HiddenSC = styled.span({
  position: 'absolute',
  width: 1,
  height: 1,
  overflow: 'hidden',
  clipPath: 'inset(50%)',
})

const OtherInputSC = styled.input(({ theme }) => ({
  ...theme.partials.text.body2,
  flex: 1,
  alignSelf: 'stretch',
  minWidth: 0,
  padding: 0,
  border: 'none',
  outline: 'none',
  background: 'transparent',
  color: theme.colors.text,
  '&::placeholder': { color: theme.colors['text-xlight'] },
}))
