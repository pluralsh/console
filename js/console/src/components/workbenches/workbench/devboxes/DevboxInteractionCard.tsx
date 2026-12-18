import {
  Button,
  CaretLeftIcon,
  CaretRightIcon,
  Checkbox,
  Chip,
  Flex,
  FormField,
  IconFrame,
  Input,
  LinkoutIcon,
  WarningIcon,
} from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import {
  DevboxElicitationAction,
  DevboxInteractionFragment,
  DevboxInteractionKind,
  DevboxInteractionResponseAttributes,
  DevboxInteractionState,
  DevboxToolCallFragment,
  useRespondDevboxInteractionMutation,
} from 'generated/graphql'
import { FormEvent, ReactNode, useState } from 'react'
import styled from 'styled-components'
import { fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { DevboxApprovalPreview } from './DevboxApprovalPreview'
import { DevboxMcpApproval, mcpApprovalId } from './DevboxMcpApproval'
import { approvalPreview } from './devboxApprovals'
import {
  AnsweredQuestions,
  ChoiceList,
  type Choice,
} from './DevboxQuestionList'

export type DevboxRespond = (
  response: DevboxInteractionResponseAttributes
) => void

export function DevboxInteraction({
  interaction,
  toolCall,
}: {
  interaction: DevboxInteractionFragment
  toolCall?: Nullable<DevboxToolCallFragment>
}) {
  const [respond, { loading, error }] = useRespondDevboxInteractionMutation()
  return (
    <DevboxInteractionCard
      interaction={interaction}
      toolCall={toolCall}
      loading={loading}
      error={error && <GqlError error={error} />}
      onRespond={(response) =>
        respond({ variables: { id: interaction.id, response } })
      }
    />
  )
}

export function DevboxInteractionCard({
  interaction,
  toolCall,
  onRespond,
  loading = false,
  error,
}: {
  interaction: DevboxInteractionFragment
  // the call a permission request was raised for, to show what it would do
  toolCall?: Nullable<DevboxToolCallFragment>
  onRespond: DevboxRespond
  loading?: boolean
  error?: ReactNode
}) {
  const pending = interaction.state === DevboxInteractionState.Pending
  const answerable = isAnswerable(interaction)
  // a workbench MCP edit approval: console's own interaction, shown and answered from console's record of the call
  const mcpApproval = mcpApprovalId(interaction)
  // once answered, the transcript's own tool call shows what ran
  const preview =
    answerable && interaction.kind === DevboxInteractionKind.Permission
      ? approvalPreview(toolCall ?? interaction.toolCall)
      : null
  if (
    !answerable &&
    interaction.state === DevboxInteractionState.Answered &&
    interaction.kind === DevboxInteractionKind.FormElicitation
  ) {
    const outcome = elicitationOutcome(
      interaction.requestedSchema,
      interaction.response,
      interaction.message
    )
    if (outcome.kind === 'answered' && outcome.answers.length) {
      const policy = interaction.answeredByPolicy?.startsWith('autonomy:')
        ? interaction.answeredByPolicy.slice('autonomy:'.length)
        : null
      return (
        <AnsweredQuestions
          data-interaction={interaction.kind}
          data-answers
          questions={outcome.answers.map(({ question, answers, notes }) => ({
            question,
            answers: answers.map((label) => ({ label })),
            notes,
          }))}
          footer={
            policy && (
              <CaptionP $color="text-xlight">
                Answered by {policy} autonomy
              </CaptionP>
            )
          }
        />
      )
    }
  }
  return (
    <InteractionSC
      $pending={answerable}
      data-interaction={interaction.kind}
    >
      {/* an MCP approval's card shows its own header, with the approval's status */}
      {!mcpApproval && (
        <Flex
          justify="space-between"
          align="center"
          gap="small"
        >
          <Body2BoldP>
            {interaction.title || defaultTitle(interaction.kind)}
          </Body2BoldP>
          {!pending && (
            <Chip
              size="small"
              severity={
                interaction.state === DevboxInteractionState.Answered
                  ? 'success'
                  : 'neutral'
              }
            >
              {interaction.state?.toLowerCase()}
              {interaction.answeredBy?.name
                ? ` by ${interaction.answeredBy.name}`
                : interaction.answeredByPolicy?.startsWith('autonomy:')
                  ? ` by ${interaction.answeredByPolicy.slice('autonomy:'.length)} autonomy`
                  : ''}
            </Chip>
          )}
        </Flex>
      )}
      {interaction.message &&
        !mcpApproval &&
        (interaction.kind === DevboxInteractionKind.FormElicitation ? (
          <QuestionLabelSC>{interaction.message}</QuestionLabelSC>
        ) : (
          <CaptionP $color="text-light">{interaction.message}</CaptionP>
        ))}
      {mcpApproval && (
        <DevboxMcpApproval
          approvalId={mcpApproval}
          title={interaction.title || defaultTitle(interaction.kind)}
          answerable={answerable}
          onRespond={onRespond}
          loading={loading}
        />
      )}
      {preview && (
        <PreviewSC>
          <DevboxApprovalPreview preview={preview} />
        </PreviewSC>
      )}
      {interaction.review && (
        <CaptionP $color="text-xlight">
          {reviewSummary(interaction.review)}
        </CaptionP>
      )}
      {!answerable &&
        interaction.state === DevboxInteractionState.Answered &&
        interaction.kind === DevboxInteractionKind.FormElicitation && (
          <AnsweredElicitation interaction={interaction} />
        )}
      {answerable && !pending && (
        <CaptionP $color="text-warning-light">
          The agent restarted before this was answered. Answering now sends your
          answer to the session as a new message.
        </CaptionP>
      )}
      {answerable &&
        !mcpApproval &&
        (interaction.kind === DevboxInteractionKind.Permission ? (
          <PermissionForm
            interaction={interaction}
            onRespond={onRespond}
            loading={loading}
          />
        ) : interaction.kind === DevboxInteractionKind.FormElicitation ? (
          <ElicitationForm
            schema={interaction.requestedSchema}
            onRespond={onRespond}
            loading={loading}
          />
        ) : interaction.kind === DevboxInteractionKind.UrlElicitation ? (
          <UrlElicitation
            url={interaction.url}
            onRespond={onRespond}
            loading={loading}
          />
        ) : (
          <ElicitationActions
            onRespond={onRespond}
            loading={loading}
          />
        ))}
      {pending && interaction.expiresAt && (
        <CaptionP $color="text-xlight">
          Expires {fromNow(interaction.expiresAt)}
        </CaptionP>
      )}
      {error}
    </InteractionSC>
  )
}

// a pending request, or one that expired because the box restarted before anyone answered: console sends a late
// answer to the thread as a prompt (Threads.respond)
// a request (console's own MCP approvals excepted: one that expired was never decided, so there's nothing to send late)
export const isAnswerable = (interaction: DevboxInteractionFragment) =>
  interaction.state === DevboxInteractionState.Pending ||
  (interaction.state === DevboxInteractionState.Expired &&
    interaction.kind !== DevboxInteractionKind.McpApproval)

export const isExpired = (interaction: DevboxInteractionFragment) =>
  interaction.state === DevboxInteractionState.Expired

// a question to answer, rather than an approval: forms (Claude's AskUserQuestion among them) and links
export const isQuestion = (interaction: DevboxInteractionFragment) =>
  interaction.kind === DevboxInteractionKind.FormElicitation ||
  interaction.kind === DevboxInteractionKind.UrlElicitation

// The questions to show in the history at the tool call that asked them, keyed by that call: this thread's own
// questions, in any state, whose call is in the loaded transcript and isn't already answered there as an approval.
// Anything else still gets a card of its own after the transcript.
export function inlineQuestions(
  interactions: DevboxInteractionFragment[],
  ownThread: (i: DevboxInteractionFragment) => boolean,
  transcriptCalls: ReadonlySet<string>,
  approvals: ReadonlySet<string>
): Map<string, DevboxInteractionFragment> {
  return new Map(
    interactions
      .filter(
        (i) =>
          ownThread(i) &&
          isQuestion(i) &&
          !!i.toolCallId &&
          transcriptCalls.has(i.toolCallId) &&
          !approvals.has(i.toolCallId)
      )
      .map((i) => [i.toolCallId ?? '', i])
  )
}

export const isInlineApproval = (interaction: DevboxInteractionFragment) =>
  interaction.state === DevboxInteractionState.Pending &&
  interaction.kind === DevboxInteractionKind.Permission

// a permission request answered in place, under the tool call it's for (or the
// subagent asking), rather than as a card of its own
export function DevboxInlineApproval({
  interaction,
  subject,
}: {
  interaction: DevboxInteractionFragment
  // what's being approved, when the tool call isn't already shown above
  subject?: ReactNode
}) {
  const [respond, { loading, error }] = useRespondDevboxInteractionMutation()
  return (
    <Flex
      direction="column"
      gap="xsmall"
      data-interaction={interaction.kind}
    >
      <Flex
        gap="small"
        align="center"
        wrap="wrap"
      >
        {subject ?? (
          <ApprovalLabelSC>
            <WarningIcon
              size={12}
              color="icon-warning"
            />
            Allow this?
          </ApprovalLabelSC>
        )}
        <PermissionForm
          interaction={interaction}
          loading={loading}
          onRespond={(response) =>
            respond({ variables: { id: interaction.id, response } })
          }
        />
      </Flex>
      {interaction.review && (
        <CaptionP $color="text-xlight">
          {reviewSummary(interaction.review)}
        </CaptionP>
      )}
      {error && <GqlError error={error} />}
    </Flex>
  )
}

// the devbox reviewer's verdict at autonomy auto, and why it still asked a human if it did
export function reviewSummary(
  review: NonNullable<DevboxInteractionFragment['review']>
): string {
  const details = [
    review.verdict &&
      (review.confidence != null
        ? `${review.verdict} at ${Math.round(review.confidence * 100)}%`
        : review.verdict),
    review.risk && review.risk !== 'none'
      ? `risk: ${review.risk.replaceAll('_', ' ')}`
      : null,
  ].filter(Boolean)
  const suffix = details.length ? ` (${details.join(', ')})` : ''
  return review.escalation
    ? `Asked you because ${review.escalation}${suffix}`
    : `Approved by the reviewer${suffix}`
}

// what was chosen for each question of an answered form (Claude's AskUserQuestion is one, with a question per field),
// so the choices read as part of the thread's history rather than being buried in the tool call
export type ElicitationAnswer = {
  key: string
  question: string
  // the chosen options' labels, or what was typed
  answers: string[]
  // free text added to a single choice's pick
  notes?: string
}

export type ElicitationOutcome =
  | { kind: 'answered'; answers: ElicitationAnswer[] }
  | { kind: 'declined' }
  | { kind: 'cancelled' }

// the response's content can arrive as the json the form sent or already decoded
function responseContent(raw: unknown): Record<string, unknown> {
  if (typeof raw === 'string') {
    try {
      const parsed = JSON.parse(raw)
      return parsed && typeof parsed === 'object' ? parsed : {}
    } catch {
      return {}
    }
  }
  return raw && typeof raw === 'object' ? (raw as Record<string, unknown>) : {}
}

const answerLabel = (value: unknown, choices?: Choice[]): string => {
  if (typeof value === 'boolean') return value ? 'Yes' : 'No'
  const text = `${value}`
  return choices?.find((c) => c.value === text)?.label ?? text
}

export function elicitationOutcome(
  rawSchema: unknown,
  response: unknown,
  // the form's message: a lone question's text when its field carries only a short header
  message?: Nullable<string>
): ElicitationOutcome {
  const res = (
    response && typeof response === 'object' ? response : {}
  ) as Record<string, unknown>
  const action = `${res.action ?? ''}`.toLowerCase()
  if (action === 'decline') return { kind: 'declined' }
  if (action === 'cancel' || res.cancelled === true)
    return { kind: 'cancelled' }

  const content = responseContent(res.content)
  const { fields } = parseElicitationSchema(rawSchema)
  const known = new Set(fields.map(([key]) => key))
  const customOf = customFields(fields)
  const lone = fields.length - customOf.size === 1
  const answers: ElicitationAnswer[] = []
  for (const [key, prop] of fields) {
    if (customOf.has(key)) continue
    const value = content[key]
    const customKey = customFieldKey(key, fields)
    const custom = customKey ? `${content[customKey] ?? ''}`.trim() : ''
    const empty = value === undefined || value === null || value === ''
    const choices = multiChoices(prop) ?? singleChoices(prop)
    const picked = empty
      ? []
      : (Array.isArray(value) ? value : [value]).map((v) =>
          answerLabel(v, choices)
        )
    if (!picked.length && !custom) continue
    // typed text joins a multi-select's picks, answers a single choice left unpicked, and is a note on one picked
    const note = !!custom && picked.length > 0 && !multiChoices(prop)
    answers.push({
      key,
      question: prop.description || (lone && message) || prop.title || key,
      answers: note || !custom ? picked : [...picked, custom],
      ...(note ? { notes: custom } : {}),
    })
  }
  // anything answered outside the schema (eg a free text note) is still shown
  for (const [key, value] of Object.entries(content)) {
    if (known.has(key) || value === undefined || value === null || value === '')
      continue
    answers.push({
      key,
      question: key,
      answers: (Array.isArray(value) ? value : [value]).map((v) =>
        typeof v === 'object' ? JSON.stringify(v) : answerLabel(v)
      ),
    })
  }
  return { kind: 'answered', answers }
}

// an answered form with no answers to list: declined, dismissed, or submitted empty (one with answers is shown as
// just its questions and answers, see AnsweredQuestions)
function AnsweredElicitation({
  interaction,
}: {
  interaction: DevboxInteractionFragment
}) {
  const outcome = elicitationOutcome(
    interaction.requestedSchema,
    interaction.response
  )
  return (
    <CaptionP $color="text-light">
      {outcome.kind === 'declined'
        ? 'Declined'
        : outcome.kind === 'cancelled'
          ? 'Dismissed without an answer'
          : 'Submitted with no answers'}
    </CaptionP>
  )
}

const defaultTitle = (kind: Nullable<DevboxInteractionKind>) =>
  kind === DevboxInteractionKind.Permission
    ? 'Permission requested'
    : kind === DevboxInteractionKind.McpApproval
      ? 'Approval requested'
      : 'The agent needs input'

const ApprovalLabelSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  color: theme.colors['text-light'],
}))

function PermissionForm({
  interaction,
  onRespond,
  loading,
}: {
  interaction: DevboxInteractionFragment
  onRespond: DevboxRespond
  loading: boolean
}) {
  const options = (interaction.options ?? []).filter(isNonNullable)
  return (
    <Flex
      gap="xsmall"
      wrap="wrap"
    >
      {options.map((option) => {
        const reject = `${option.kind ?? ''}`.startsWith('reject')
        return (
          <Button
            key={option.optionId}
            xsmall
            secondary={reject || `${option.kind}`.endsWith('always')}
            destructive={reject && `${option.kind}`.endsWith('always')}
            disabled={loading}
            onClick={() => onRespond({ optionId: option.optionId })}
          >
            {option.name || option.optionId}
          </Button>
        )
      })}
      <Button
        xsmall
        tertiary
        disabled={loading}
        onClick={() => onRespond({ cancelled: true })}
      >
        Cancel
      </Button>
    </Flex>
  )
}

type SchemaProperty = {
  type?: string
  title?: string
  description?: string
  enum?: string[]
  enumNames?: string[]
  oneOf?: { const: string; title?: string }[]
  // a multi-select question (Claude's AskUserQuestion with multiSelect): an array of choices
  items?: {
    enum?: string[]
    enumNames?: string[]
    anyOf?: { const: string; title?: string }[]
    oneOf?: { const: string; title?: string }[]
  }
  minItems?: number
  maxItems?: number
  format?: string
  minimum?: number
  maximum?: number
  minLength?: number
  maxLength?: number
  default?: unknown
}

type ElicitationSchema = {
  properties?: Record<string, SchemaProperty>
  required?: string[]
}

type FormValue = string | boolean | string[]
type FormValues = Record<string, FormValue>

// a single choice's options: enum (with enumNames) or oneOf
function singleChoices(prop: SchemaProperty): Choice[] | undefined {
  return recommendedFirst(
    prop.enum
      ? prop.enum.map((v, i) => ({ value: v, label: prop.enumNames?.[i] ?? v }))
      : prop.oneOf?.map((o) => ({ value: o.const, label: o.title ?? o.const }))
  )
}

// a multi-select's options: the items' enum, anyOf or oneOf
export function multiChoices(prop: SchemaProperty): Choice[] | undefined {
  if (prop.type !== 'array' || !prop.items) return undefined
  const { items } = prop
  const options = items.anyOf ?? items.oneOf
  return recommendedFirst(
    items.enum
      ? items.enum.map((v, i) => ({
          value: v,
          label: items.enumNames?.[i] ?? v,
        }))
      : options?.map((o) => ({ value: o.const, label: o.title ?? o.const }))
  )
}

// agents mark the option they recommend with "(Recommended)" (Claude's AskUserQuestion asks for it, and to list it
// first, which models don't reliably do); it leads the list whatever order it came in, the rest keep theirs
const RECOMMENDED = /\(recommended\)/i

export function recommendedFirst<T extends { label: string }>(
  choices: T[] | undefined
): T[] | undefined {
  if (!choices) return choices
  return [
    ...choices.filter((c) => RECOMMENDED.test(c.label)),
    ...choices.filter((c) => !RECOMMENDED.test(c.label)),
  ]
}

export function parseElicitationSchema(raw: unknown): {
  fields: [string, SchemaProperty][]
  required: Set<string>
} {
  const schema = (
    raw && typeof raw === 'object' ? raw : {}
  ) as ElicitationSchema
  return {
    fields: Object.entries(schema.properties ?? {}),
    required: new Set(schema.required ?? []),
  }
}

// The free text "Other" field paired with a choice: claude-agent-acp sends each AskUserQuestion question as
// `question_<n>`, followed by an optional `question_<n>_custom` string the user can type their own answer in
const CUSTOM_SUFFIX = '_custom'

export function customFieldKey(
  key: string,
  fields: [string, SchemaProperty][]
): string | undefined {
  const custom = `${key}${CUSTOM_SUFFIX}`
  const prop = fields.find(([k]) => k === custom)?.[1]
  return prop &&
    prop.type === 'string' &&
    !multiChoices(prop) &&
    !singleChoices(prop)
    ? custom
    : undefined
}

// the custom fields of the form's choices, mapped to the choice each belongs to
export function customFields(
  fields: [string, SchemaProperty][]
): Map<string, string> {
  const custom = new Map<string, string>()
  for (const [key, prop] of fields) {
    if (!(multiChoices(prop) ?? singleChoices(prop))) continue
    const k = customFieldKey(key, fields)
    if (k) custom.set(k, key)
  }
  return custom
}

export function validateElicitation(
  raw: unknown,
  values: FormValues
): Record<string, string> {
  const { fields, required } = parseElicitationSchema(raw)
  const errors: Record<string, string> = {}
  for (const [key, prop] of fields) {
    const value = values[key]
    const customKey = customFieldKey(key, fields)
    const empty =
      value === undefined ||
      value === '' ||
      (Array.isArray(value) && value.length === 0)
    if (empty && customKey && `${values[customKey] ?? ''}`.trim()) continue
    if (empty) {
      if (required.has(key) && prop.type !== 'boolean')
        errors[key] = prop.type === 'array' ? 'Pick at least one' : 'Required'
      continue
    }
    if (Array.isArray(value)) {
      if (prop.minItems != null && value.length < prop.minItems)
        errors[key] = `Pick at least ${prop.minItems}`
      else if (prop.maxItems != null && value.length > prop.maxItems)
        errors[key] = `Pick at most ${prop.maxItems}`
    } else if (prop.type === 'number' || prop.type === 'integer') {
      const n = Number(value)
      if (!Number.isFinite(n)) errors[key] = 'Enter a number'
      else if (prop.type === 'integer' && !Number.isInteger(n))
        errors[key] = 'Enter a whole number'
      else if (prop.minimum != null && n < prop.minimum)
        errors[key] = `At least ${prop.minimum}`
      else if (prop.maximum != null && n > prop.maximum)
        errors[key] = `At most ${prop.maximum}`
    } else if (prop.type === 'string' && typeof value === 'string') {
      if (prop.minLength != null && value.length < prop.minLength)
        errors[key] = `At least ${prop.minLength} characters`
      else if (prop.maxLength != null && value.length > prop.maxLength)
        errors[key] = `At most ${prop.maxLength} characters`
      else if (prop.format === 'email' && !/^\S+@\S+\.\S+$/.test(value))
        errors[key] = 'Enter an email address'
      else if (prop.format === 'uri' && !/^[a-z][a-z0-9+.-]*:\S+$/i.test(value))
        errors[key] = 'Enter a URL'
    }
  }
  return errors
}

export function elicitationContent(raw: unknown, values: FormValues) {
  const { fields } = parseElicitationSchema(raw)
  const content: Record<string, unknown> = {}
  for (const [key, prop] of fields) {
    const value = values[key]
    if (
      value === undefined ||
      value === '' ||
      (Array.isArray(value) && value.length === 0)
    )
      continue
    content[key] =
      prop.type === 'number' || prop.type === 'integer' ? Number(value) : value
  }
  return content
}

function initialValues(raw: unknown): FormValues {
  const values: FormValues = {}
  for (const [key, prop] of parseElicitationSchema(raw).fields) {
    if (Array.isArray(prop.default))
      values[key] = prop.default.map((v) => `${v}`)
    else if (prop.default !== undefined)
      values[key] =
        typeof prop.default === 'boolean' ? prop.default : `${prop.default}`
    else if (prop.type === 'boolean') values[key] = false
    else if (prop.type === 'array') values[key] = []
  }
  return values
}

function ElicitationForm({
  schema,
  onRespond,
  loading,
}: {
  schema: unknown
  onRespond: DevboxRespond
  loading: boolean
}) {
  const { fields, required } = parseElicitationSchema(schema)
  const [values, setValues] = useState<FormValues>(() => initialValues(schema))
  // the fields whose errors are shown: a step's once its Next is tried, every field's once Submit is
  const [touched, setTouched] = useState<Record<string, boolean>>({})
  // the choices whose "Other" row is picked, typed in or not
  const [otherOn, setOtherOn] = useState<Record<string, boolean>>({})
  const customOf = customFields(fields)
  const errors = validateElicitation(schema, values)
  const invalid = Object.keys(errors).length > 0

  // one question per step; a choice's free text companion (`<key>_custom`) is shown as its last option instead
  const steps = fields.filter(([key]) => !customOf.has(key))
  const [step, setStep] = useState(0)
  const current = Math.min(step, Math.max(steps.length - 1, 0))
  const last = current >= steps.length - 1
  const stepKeys = (i: number) => {
    if (!steps[i]) return []
    const [key] = steps[i]
    const customKey = customFieldKey(key, fields)
    return customKey ? [key, customKey] : [key]
  }
  const stepInvalid = (i: number) => stepKeys(i).some((k) => errors[k])
  const touch = (keys: string[]) =>
    setTouched((s) => ({
      ...s,
      ...Object.fromEntries(keys.map((k) => [k, true])),
    }))

  const next = () => {
    touch(stepKeys(current))
    if (!stepInvalid(current)) setStep(current + 1)
  }

  // moves on leaving the question unanswered: its values are dropped rather than reset, so a default isn't sent
  // as an answer the user skipped
  const skip = () => {
    const keys = stepKeys(current)
    setValues((s) =>
      Object.fromEntries(Object.entries(s).filter(([k]) => !keys.includes(k)))
    )
    setOtherOn((s) => ({ ...s, [keys[0]]: false }))
    setStep(current + 1)
  }

  const submit = (e: FormEvent) => {
    e.preventDefault()
    // enter in a text field steps forward until the last question
    if (!last) return next()
    touch(fields.map(([key]) => key))
    if (invalid) {
      const first = steps.findIndex((_, i) => stepInvalid(i))
      if (first >= 0) setStep(first)
      return
    }
    onRespond({
      action: DevboxElicitationAction.Accept,
      // the Json scalar only parses JSON-encoded strings
      content: JSON.stringify(elicitationContent(schema, values)),
    })
  }

  const renderField = ([key, prop]: (typeof fields)[number]) => {
    const set = (v: FormValue) => setValues((s) => ({ ...s, [key]: v }))
    const label = prop.title || key
    const err = touched[key] ? errors[key] : undefined
    const multi = multiChoices(prop)
    const choices = multi ?? singleChoices(prop)
    if (choices) {
      const customKey = customFieldKey(key, fields)
      const value = values[key]
      const picked = Array.isArray(value)
        ? value
        : typeof value === 'string' && value
          ? [value]
          : []
      const custom = customKey ? `${values[customKey] ?? ''}` : ''
      // the Other field has no field of its own to show its error under
      const customErr =
        customKey && touched[customKey] ? errors[customKey] : undefined
      const otherPicked = !!otherOn[key] || !!custom
      const setOther = (on: boolean, text = custom) => {
        if (!customKey) return
        setOtherOn((s) => ({ ...s, [key]: on }))
        setValues((s) => ({
          ...s,
          // a single choice is answered by one thing: an option, or what was typed
          ...(on && !multi ? { [key]: '' } : {}),
          [customKey]: on ? text : '',
        }))
      }
      const pick = (v: string, on: boolean) => {
        if (!multi && customKey) setOther(false)
        set(
          !multi
            ? v
            : on
              ? multi
                  .map((c) => c.value)
                  .filter((c) => c === v || picked.includes(c))
              : picked.filter((c) => c !== v)
        )
      }
      const header = prop.title && prop.title !== key ? prop.title : null
      const question =
        prop.description && prop.description !== header
          ? prop.description
          : null
      return (
        <Flex
          key={key}
          direction="column"
          gap="xsmall"
        >
          {(header || multi) && (
            <QuestionHeaderSC>
              {[header, multi && 'pick any'].filter(Boolean).join(' · ')}
            </QuestionHeaderSC>
          )}
          {question && <QuestionLabelSC>{question}</QuestionLabelSC>}
          <ChoiceList
            label={question ?? header ?? key}
            choices={choices}
            picked={picked}
            multi={!!multi}
            onPick={pick}
            other={
              customKey
                ? {
                    value: custom,
                    on: otherPicked,
                    placeholder: 'Other…',
                    onPick: (on) => setOther(on),
                    onChange: (text) => setOther(true, text),
                  }
                : undefined
            }
          />
          {(err || customErr) && (
            <CaptionP $color="text-danger">{err || customErr}</CaptionP>
          )}
        </Flex>
      )
    }
    if (prop.type === 'boolean')
      return (
        <Checkbox
          key={key}
          small
          checked={!!values[key]}
          onChange={(e) => set(e.target.checked)}
        >
          {label}
        </Checkbox>
      )
    return (
      <FormField
        key={key}
        label={label}
        required={required.has(key)}
        hint={err ?? prop.description}
        error={!!err}
      >
        <Input
          small
          inputProps={{ 'aria-label': label }}
          type={
            prop.type === 'number' || prop.type === 'integer'
              ? 'number'
              : prop.format === 'email'
                ? 'email'
                : 'text'
          }
          value={(values[key] as string) ?? ''}
          onChange={(e) => set(e.currentTarget.value)}
        />
      </FormField>
    )
  }

  const stepTouched = stepKeys(current).some((k) => touched[k])
  const [currentKey] = steps[current] ?? []

  return (
    <form onSubmit={submit}>
      <Flex
        direction="column"
        gap="medium"
      >
        {steps[current] && renderField(steps[current])}
        <StepperFooterSC>
          {steps.length > 1 ? (
            <Flex
              align="center"
              gap="xxsmall"
            >
              <IconFrame
                clickable
                size="small"
                textValue="Previous question"
                icon={<CaretLeftIcon />}
                disabled={current === 0}
                onClick={() => setStep(current - 1)}
              />
              <StepCountSC aria-live="polite">
                {current + 1} of {steps.length}
              </StepCountSC>
              <IconFrame
                clickable
                size="small"
                textValue="Next question"
                icon={<CaretRightIcon />}
                disabled={last}
                onClick={() => setStep(current + 1)}
              />
            </Flex>
          ) : (
            <div />
          )}
          <Flex
            gap="small"
            align="center"
          >
            <ElicitationActions
              onRespond={onRespond}
              loading={loading}
            />
            {!last && currentKey && !required.has(currentKey) && (
              <Button
                xsmall
                tertiary
                type="button"
                onClick={skip}
              >
                Skip
              </Button>
            )}
            {/* keyed apart: as one reused element, the click on Next re-rendered it as Submit before the click's
                default action ran, which then submitted the form with the last question unanswered */}
            {last ? (
              <Button
                key="submit"
                xsmall
                type="submit"
                loading={loading}
              >
                Submit
              </Button>
            ) : (
              <Button
                key="next"
                xsmall
                type="button"
                disabled={stepTouched && stepInvalid(current)}
                onClick={next}
              >
                Next
              </Button>
            )}
          </Flex>
        </StepperFooterSC>
      </Flex>
    </form>
  )
}

function UrlElicitation({
  url,
  onRespond,
  loading,
}: {
  url: Nullable<string>
  onRespond: DevboxRespond
  loading: boolean
}) {
  const safe = !!url && /^https?:\/\//i.test(url)
  return (
    <Flex
      direction="column"
      gap="small"
    >
      {url && <UrlSC>{url}</UrlSC>}
      <Flex gap="small">
        <Button
          xsmall
          as="a"
          href={safe ? url : undefined}
          target="_blank"
          rel="noopener noreferrer"
          disabled={!safe}
          endIcon={<LinkoutIcon />}
        >
          Open link
        </Button>
        <Button
          xsmall
          secondary
          disabled={loading}
          onClick={() => onRespond({ action: DevboxElicitationAction.Accept })}
        >
          I'm done
        </Button>
        <ElicitationActions
          onRespond={onRespond}
          loading={loading}
        />
      </Flex>
    </Flex>
  )
}

function ElicitationActions({
  onRespond,
  loading,
}: {
  onRespond: DevboxRespond
  loading: boolean
}) {
  return (
    <>
      <Button
        xsmall
        secondary
        type="button"
        disabled={loading}
        onClick={() => onRespond({ action: DevboxElicitationAction.Decline })}
      >
        Decline
      </Button>
      <Button
        xsmall
        tertiary
        type="button"
        disabled={loading}
        onClick={() => onRespond({ action: DevboxElicitationAction.Cancel })}
      >
        Cancel
      </Button>
    </>
  )
}

const InteractionSC = styled.div<{ $pending: boolean }>(
  ({ theme, $pending }) => ({
    display: 'flex',
    flexDirection: 'column',
    gap: theme.spacing.small,
    padding: theme.spacing.medium,
    borderRadius: theme.borderRadiuses.large,
    border: `1px solid ${
      $pending ? theme.colors['border-warning'] : theme.colors.border
    }`,
    backgroundColor: theme.colors['fill-one'],
  })
)

const PreviewSC = styled.div({ minWidth: 0 })

const StepperFooterSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: theme.spacing.small,
}))

const StepCountSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-light'],
  fontVariantNumeric: 'tabular-nums',
}))

const QuestionHeaderSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
}))

const QuestionLabelSC = styled.div(({ theme }) => ({
  ...theme.partials.text.body2,
  color: theme.colors.text,
}))

const UrlSC = styled.code(({ theme }) => ({
  ...theme.partials.text.code,
  wordBreak: 'break-all',
  color: theme.colors['text-light'],
}))
