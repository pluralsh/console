import {
  Accordion,
  AccordionItem,
  AgentLoadingIcon,
  Code,
  Flex,
  getLastStringChild,
  markdownSanitizeSchema,
  Modal,
} from '@pluralsh/design-system'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { Body2P, shimmerWithinCss } from 'components/utils/typography/Text'
import { ChatFragment, ChatType } from 'generated/graphql'
import { isNil } from 'lodash'
import {
  ComponentProps,
  memo,
  ReactElement,
  ReactNode,
  useRef,
  useState,
} from 'react'
import ReactMarkdown from 'react-markdown'
import rehypeRaw from 'rehype-raw'
import rehypeSanitize from 'rehype-sanitize'
import remarkGfm from 'remark-gfm'
import styled, { CSSProperties, useTheme } from 'styled-components'
import { chatHeadingText, chatListCss } from '../ChatMarkdown'
import {
  EXPANDED_PREVIEW_LINES,
  previewFadeCss,
  ShowMoreSC,
  ToolCallContent,
  toolOutputTextCss,
  toolSurfaceCss,
  useCanExpand,
  useExpandedFor,
  useQuietToolCodeCss,
} from '../ToolCallContent'
import {
  getCommand,
  getPython,
  isCmdToolKind,
  resolveToolCallKind,
  shouldUnfurlCmdTool,
  toolCallDisplayDescription,
  toolCallDisplaySubtitle,
  toolCallTitle,
} from '../toolCallDisplay'
import { ToolCallKindIcon } from '../toolCallIcons'

import {
  CHIP_ATTRIBUTE_SCHEMA,
  PLRL_CHIP_TAG_NAMES,
} from '../input/autocomplete/mentionTypes'
import { plrlChipComponents } from '../input/autocomplete/PlrlChipMdRenderers'
import {
  DEVBOX_COMMAND_ATTRIBUTES,
  DEVBOX_COMMAND_TAG,
  DEVBOX_FILE_ATTRIBUTES,
  DEVBOX_FILE_TAG,
  DevboxMarkdownLink,
  devboxFileChipComponents,
} from '../DevboxFileChip'
import {
  PLRL_FILE_ATTRIBUTES,
  PLRL_FILE_TAG,
  plrlFileChipComponents,
} from '../PlrlFileChip'

const chipSanitizeSchema = {
  ...markdownSanitizeSchema,
  tagNames: [
    ...(markdownSanitizeSchema.tagNames ?? []),
    ...PLRL_CHIP_TAG_NAMES,
    PLRL_FILE_TAG,
    DEVBOX_FILE_TAG,
    DEVBOX_COMMAND_TAG,
  ],
  attributes: {
    ...markdownSanitizeSchema.attributes,
    ...CHIP_ATTRIBUTE_SCHEMA,
    [PLRL_FILE_TAG]: PLRL_FILE_ATTRIBUTES,
    [DEVBOX_FILE_TAG]: DEVBOX_FILE_ATTRIBUTES,
    [DEVBOX_COMMAND_TAG]: DEVBOX_COMMAND_ATTRIBUTES,
  },
}

const REHYPE_PLUGINS: ComponentProps<typeof ReactMarkdown>['rehypePlugins'] = [
  rehypeRaw,
  [rehypeSanitize, chipSanitizeSchema],
]

export function MultiThreadViewerMessage({
  message,
}: {
  message: ChatFragment
}) {
  switch (message.type) {
    case ChatType.Tool:
      return (
        <SimpleToolCall
          content={message.content ?? ''}
          attributes={message.attributes}
        />
      )
    case ChatType.Text:
    default:
      return <SimplifiedMarkdown text={message.content ?? ''} />
  }
}

export function SimpleToolCall({
  content,
  attributes,
  isPending,
  toolRuntime,
  customResultBody,
  customLabel,
  customTitle,
  customSubtitle,
  leadingIcon,
  commandIcon,
  shimmer = false,
  standaloneCommand = false,
}: {
  content?: ChatFragment['content']
  attributes: ChatFragment['attributes']
  isPending?: boolean
  toolRuntime?: string
  customResultBody?: ReactNode
  customLabel?: ReactNode
  customTitle?: string
  customSubtitle?: string
  leadingIcon?: ReactNode
  /** Pinned to the corner of a standalone command, which has no label to carry a leading icon. */
  commandIcon?: ReactNode
  /** Sweep loading text inside code and log boxes without treating the call as pending. */
  shimmer?: boolean
  /** Render shell commands without the surrounding tool label/accordion. */
  standaloneCommand?: boolean
}) {
  const theme = useTheme()
  const { spacing } = theme
  const quietCodeCss = useQuietToolCodeCss()
  const showShimmer = isPending || shimmer
  const codeCss = {
    ...quietCodeCss,
    ...(showShimmer && shimmerWithinCss(theme)),
  }
  const toolName = attributes?.tool?.name ?? ''
  const args = attributes?.tool?.arguments
  const kind = resolveToolCallKind(toolName, args)
  const autoUnfurl = shouldUnfurlCmdTool({ kind, isPending })
  const [cmdOpen, setCmdOpen] = useState(autoUnfurl)
  const [prevAutoUnfurl, setPrevAutoUnfurl] = useState(autoUnfurl)
  if (autoUnfurl !== prevAutoUnfurl) {
    setPrevAutoUnfurl(autoUnfurl)
    setCmdOpen(autoUnfurl)
  }

  const title =
    customTitle ??
    toolCallTitle({ name: toolName, kind, args, pending: isPending })
  const subtitle =
    customSubtitle ?? toolCallDisplaySubtitle(kind, toolName, args, content)
  const resolvedLeadingIcon =
    leadingIcon ??
    (isPending && kind === 'subagent' ? (
      <AgentLoadingIcon
        size={12}
        variant="cursorEq"
      />
    ) : (
      <ToolCallKindIcon kind={kind} />
    ))
  const label = customLabel ?? (
    <ToolCallLineLabel
      title={title}
      subtitle={subtitle}
      runtime={toolRuntime}
      isPending={showShimmer}
      leadingIcon={resolvedLeadingIcon}
    />
  )
  const accordionProps = {
    label,
    hoverCaret: true,
    ...(isCmdToolKind(kind) && { isOpen: cmdOpen, setIsOpen: setCmdOpen }),
  }

  switch (kind) {
    case 'bash':
    case 'command_execution': {
      const command = getCommand(toolName, args)
      const description = toolCallDisplayDescription(args)
      const shellLabel = customLabel ?? (
        <ToolCallLineLabel
          title={customTitle ?? (description || title)}
          subtitle={description ? undefined : subtitle}
          runtime={toolRuntime}
          isPending={showShimmer}
          leadingIcon={resolvedLeadingIcon}
        />
      )
      const commandBody = (
        <ShellCommandBodySC $hasHeader={standaloneCommand || !!description}>
          {standaloneCommand && commandIcon && (
            <CommandIconSC>{commandIcon}</CommandIconSC>
          )}
          <ShellCommandPreview
            command={command}
            shimmer={showShimmer}
            reserveIconSpace={standaloneCommand && !!commandIcon}
          />
          <ToolCallContent
            content={content ?? ''}
            attributes={attributes}
            customResultBody={customResultBody}
            hideArguments
            flushTop
            isPending={isPending}
            shimmer={showShimmer}
            transparent
            maxOutputHeight={standaloneCommand && !isPending ? undefined : 240}
            collapsedOutputLines={
              standaloneCommand && !isPending ? 5 : undefined
            }
            ansiOutput
          />
        </ShellCommandBodySC>
      )

      if (standaloneCommand) return commandBody

      return (
        <SimpleAccordion
          {...accordionProps}
          label={shellLabel}
          accordionStyles={
            description
              ? {
                  background: 'transparent',
                  border: theme.borders['fill-two'],
                  borderRadius: theme.borderRadiuses.medium,
                  overflow: 'hidden',
                }
              : undefined
          }
          triggerWrapperStyles={
            description
              ? {
                  width: '100%',
                  maxWidth: '100%',
                  boxSizing: 'border-box',
                  padding: `${spacing.xsmall} ${spacing.small}`,
                }
              : undefined
          }
        >
          {commandBody}
        </SimpleAccordion>
      )
    }
    case 'python_sandbox': {
      const python = getPython(args)
      return (
        <SimpleAccordion {...accordionProps}>
          <Flex
            direction="column"
            gap="xsmall"
            minWidth={0}
            width="100%"
            marginTop={spacing.xsmall}
          >
            <Code
              language="python"
              showHeader={false}
              fillLevel={0}
              css={codeCss}
            >
              {python}
            </Code>
            <ToolCallContent
              content={content ?? ''}
              attributes={attributes}
              customResultBody={customResultBody}
              hideArguments
              flushTop
              isPending={isPending}
              shimmer={showShimmer}
            />
          </Flex>
        </SimpleAccordion>
      )
    }
    default:
      return (
        <SimpleAccordion {...accordionProps}>
          <ToolCallContent
            content={content ?? ''}
            attributes={attributes}
            customResultBody={customResultBody}
            isPending={isPending}
            shimmer={showShimmer}
          />
        </SimpleAccordion>
      )
  }
}

function CodeBlockLabel({
  language,
  content,
}: {
  language?: string
  content: string
}) {
  const [isOpen, setIsOpen] = useState(false)
  const isMermaid = language === 'mermaid'

  // Mermaid stays click-to-modal; other fences render once with no language chrome
  // (Code's language header duplicates a "PYTHON BLOCK"-style label).
  if (isMermaid) {
    return (
      <>
        <ClickableLabelSC onClick={() => setIsOpen(true)}>
          <Body2P $color="text-xlight">DRAFTED MERMAID DIAGRAM</Body2P>
        </ClickableLabelSC>
        <Modal
          open={isOpen}
          onClose={() => setIsOpen(false)}
          header="Mermaid Diagram"
          size="large"
        >
          <Code language={language}>{content}</Code>
        </Modal>
      </>
    )
  }

  return (
    <Code
      language={language}
      showHeader={false}
    >
      {content}
    </Code>
  )
}

// memoized, as parsing is costly and it's rendered in long lists (job cards)
export const SimplifiedMarkdown = memo(function SimplifiedMarkdown({
  text,
  rootLayout = 'flex',
  size = 'body2',
  tone,
}: {
  text: string
  /** `block` keeps chip/custom nodes inline inside `<p>`; `flex` stacks each mdast block (can split chips to their own row). */
  rootLayout?: 'flex' | 'block'
  /** Stream UI stays body2; hierarchy is via `tone` color. */
  size?: 'body1' | 'body2'
  /**
   * Emphasis via DS text fills (same size):
   * - major — findings / conclusions (`text`)
   * - thought — reasoning / prompts (`text-long-form`)
   * - meta — tools / status (`text-xlight`)
   * - faint — reasoning under a meta header (`text-input-disabled`)
   */
  tone?: 'major' | 'thought' | 'meta' | 'faint'
}) {
  const Root = rootLayout === 'block' ? SimpleMarkdownBlockSC : SimpleMarkdownSC
  const resolvedTone = tone ?? 'thought'

  return (
    <Root
      $size={size}
      $tone={resolvedTone}
    >
      <ReactMarkdown
        remarkPlugins={REMARK_PLUGINS}
        rehypePlugins={REHYPE_PLUGINS}
        components={SIMPLIFIED_MARKDOWN_COMPONENTS}
      >
        {text}
      </ReactMarkdown>
    </Root>
  )
})

function ToolCallLineLabel({
  title,
  subtitle,
  runtime,
  isPending,
  leadingIcon,
}: {
  title: string
  subtitle?: string
  runtime?: string
  isPending?: boolean
  leadingIcon?: ReactNode
}) {
  return (
    <ToolCallLineSC>
      {leadingIcon}
      <Body2P
        as="span"
        className="title"
        $color="text-xlight"
        $shimmer={isPending}
      >
        {title}
      </Body2P>
      {subtitle && (
        <Body2P
          as="span"
          className="subtitle"
          $color="text-disabled"
          $shimmer={isPending}
        >
          {subtitle}
        </Body2P>
      )}
      {runtime && (
        <Body2P
          as="span"
          className="runtime"
          $color="text-disabled"
          $shimmer={isPending}
        >
          · {runtime}
        </Body2P>
      )}
    </ToolCallLineSC>
  )
}

const ARBITRARY_VALUE_NAME = 'value'
export function SimpleAccordion({
  label,
  defaultOpen = false,
  isOpen,
  setIsOpen,
  loading = false,
  children,
  accordionStyles,
  hoverCaret = false,
  caret,
  triggerWrapperStyles,
  ...props
}: {
  label?: ReactNode
  defaultOpen?: boolean
  isOpen?: boolean
  setIsOpen?: (isOpen: boolean) => void
  loading?: boolean
  accordionStyles?: CSSProperties
  /** Hide caret until hover; keep it visible (pointing down) while open. */
  hoverCaret?: boolean
  children: ReactNode
} & Partial<ComponentProps<typeof AccordionItem>>) {
  const resolvedCaret = caret ?? (hoverCaret ? 'right-quarter-mirror' : 'none')

  const accordion = (
    <Accordion
      type="single"
      defaultValue={defaultOpen ? ARBITRARY_VALUE_NAME : undefined}
      value={isOpen ? ARBITRARY_VALUE_NAME : isNil(isOpen) ? undefined : ''}
      onValueChange={(value) => setIsOpen?.(value === 'value')}
      css={{
        background: 'none',
        border: 'none',
        boxShadow: 'none',
        width: '100%',
        ...accordionStyles,
      }}
    >
      <AccordionItem
        value={ARBITRARY_VALUE_NAME}
        trigger={
          loading ? (
            <RectangleSkeleton />
          ) : typeof label === 'string' ? (
            <Body2P $color="text-xlight">{label}</Body2P>
          ) : (
            <AccordionLabelSC>{label}</AccordionLabelSC>
          )
        }
        padding="none"
        caret={resolvedCaret}
        triggerWrapperStyles={{
          ...(hoverCaret ? hoverCaretTriggerStyles : undefined),
          ...triggerWrapperStyles,
        }}
        {...props}
      >
        {children}
      </AccordionItem>
    </Accordion>
  )

  if (!hoverCaret) return accordion

  return <HoverCaretAccordionSC>{accordion}</HoverCaretAccordionSC>
}

/** Shared hover-caret rules — only the accordion's own caret (direct child `.icon`). */
export const hoverCaretAccordionCss = {
  // !important beats Accordion TriggerSC icon rules from the design system.
  // Use `>` so nested IconFrame / status icons stay visible.
  '& button > .icon': {
    width: 10,
    opacity: '0 !important',
    transition: 'opacity 0.15s ease, rotate 0.3s ease, scale 0.3s ease',
  },
  '& button:hover > .icon, & button[data-state="open"] > .icon': {
    opacity: '1 !important',
  },
} as const

/** Ensures tool-row carets are hover-only (visible while open). */
const HoverCaretAccordionSC = styled.div({
  width: '100%',
  ...hoverCaretAccordionCss,
})

export const hoverCaretTriggerStyles = {
  justifyContent: 'flex-start',
  width: 'fit-content',
  maxWidth: '100%',
  gap: '0.375rem',
} as const

/** Keeps styled tool labels on one line; size to content so caret sits after the text. */
const AccordionLabelSC = styled.span(({ theme }) => ({
  ...theme.partials.text.body2,
  flex: '0 1 auto',
  minWidth: 0,
  maxWidth: '100%',
  overflow: 'hidden',
  textAlign: 'left',
}))

const ToolCallLineSC = styled.span(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  minWidth: 0,
  maxWidth: '100%',
  overflow: 'hidden',
  whiteSpace: 'nowrap',
  '.title': {
    flexShrink: 0,
  },
  '.subtitle': {
    minWidth: 0,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
  },
  '.runtime': {
    flexShrink: 0,
  },
}))

/** Long commands wrap rather than scroll sideways, then fold like tool output. */
function ShellCommandPreview({
  command,
  shimmer,
  reserveIconSpace,
}: {
  command: string
  shimmer: boolean
  reserveIconSpace: boolean
}) {
  const theme = useTheme()
  const scrollRef = useRef<HTMLDivElement>(null)
  const [expanded, toggleExpanded] = useExpandedFor(command)

  const canExpand = useCanExpand({
    ref: scrollRef,
    contentKey: command,
    expanded,
  })

  return (
    <CommandBoxSC>
      {/* The shimmer's background-clip: text breaks on a scrolling element, so a plain div scrolls, not the pre. */}
      <CommandScrollSC
        ref={scrollRef}
        $expanded={expanded}
        $fade={canExpand && !expanded}
      >
        <Code
          language="shell-command"
          showHeader={false}
          fillLevel={0}
          css={{
            '&&': {
              border: 'none',
              borderRadius: 0,
              backgroundColor: 'transparent',
            },
            '& pre': {
              ...toolOutputTextCss(theme),
              whiteSpace: 'pre-wrap',
              overflowWrap: 'anywhere',
              ...(reserveIconSpace && { paddingRight: theme.spacing.large }),
            },
            ...(shimmer && shimmerWithinCss(theme)),
          }}
        >
          {`$ ${command}`}
        </Code>
      </CommandScrollSC>
      {canExpand && (
        <ShowMoreSC
          type="button"
          aria-expanded={expanded}
          onClick={toggleExpanded}
        >
          {expanded ? 'Show less' : 'Show more'}
        </ShowMoreSC>
      )}
    </CommandBoxSC>
  )
}

const COMMAND_COLLAPSED_LINES = 4

const CommandScrollSC = styled.div<{ $expanded: boolean; $fade: boolean }>(
  ({ theme, $expanded, $fade }) => ({
    minHeight: 0,
    lineHeight: toolOutputTextCss(theme).lineHeight,
    // Code pads its content by spacing.small on each side.
    maxHeight: `calc(${$expanded ? EXPANDED_PREVIEW_LINES : COMMAND_COLLAPSED_LINES}lh + 2 * ${theme.spacing.small})`,
    overflow: $expanded ? 'auto' : 'hidden',
    ...($fade && previewFadeCss),
  })
)

const CommandBoxSC = styled.div(({ theme }) => ({
  ...toolSurfaceCss(theme),
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
  overflow: 'hidden',
  borderTopLeftRadius: theme.borderRadiuses.large,
  borderTopRightRadius: theme.borderRadiuses.large,
}))

const ShellCommandBodySC = styled.div<{ $hasHeader: boolean }>(
  ({ theme, $hasHeader }) => ({
    display: 'flex',
    flexDirection: 'column',
    gap: 0,
    minWidth: 0,
    width: '100%',
    marginTop: $hasHeader ? 0 : theme.spacing.small,
    boxSizing: 'border-box',
    // the output (drawn transparent) sits on the same surface as the command
    backgroundColor: toolSurfaceCss(theme).backgroundColor,
    borderRadius: theme.borderRadiuses.large,
    position: 'relative',
  })
)

const CommandIconSC = styled.div(({ theme }) => ({
  position: 'absolute',
  top: theme.spacing.small,
  right: theme.spacing.small,
  zIndex: 1,
  display: 'flex',
  pointerEvents: 'none',
}))

export const ClickableLabelSC = styled.button(() => ({
  background: 'none',
  border: 'none',
  padding: 0,
  cursor: 'pointer',
  textAlign: 'left',
}))

const SimpleMarkdownSC = styled.div<{
  $size?: 'body1' | 'body2'
  $tone?: 'major' | 'thought' | 'meta' | 'faint'
}>(({ theme, $size = 'body2', $tone }) => ({
  ...($size === 'body1'
    ? theme.partials.text.body1
    : theme.partials.text.body2LooseLineHeight),
  color:
    theme.colors[
      $tone === 'major'
        ? 'text'
        : $tone === 'meta'
          ? 'text-xlight'
          : $tone === 'faint'
            ? 'text-input-disabled'
            : $tone === 'thought'
              ? 'text-long-form'
              : 'text-light'
    ],
  display: 'flex',
  flexDirection: 'column',
  gap: $tone === 'major' ? theme.spacing.small : theme.spacing.xsmall,
}))

/** Normal block flow so inline chips stay in the same `<p>`; typography comes from size/tone props. */
const SimpleMarkdownBlockSC = styled.div<{
  $size?: 'body1' | 'body2'
  $tone?: 'major' | 'thought' | 'meta' | 'faint'
}>(({ theme, $size = 'body2', $tone }) => ({
  ...($size === 'body1'
    ? theme.partials.text.body1
    : theme.partials.text.body2LooseLineHeight),
  color:
    theme.colors[
      $tone === 'major'
        ? 'text'
        : $tone === 'meta'
          ? 'text-xlight'
          : $tone === 'faint'
            ? 'text-input-disabled'
            : $tone === 'thought'
              ? 'text-long-form'
              : 'text-light'
    ],
  display: 'block',
  '& > *:not(:last-child)': {
    marginBottom:
      $tone === 'major' ? theme.spacing.small : theme.spacing.xsmall,
  },
}))

const ParagraphSC = styled.p(() => ({
  margin: 0,
}))

type HeadingLevel = 1 | 2 | 3 | 4 | 5 | 6

/**
 * Same type scale as ChatMarkdown, but color follows the tone and spacing
 * stays compact for streamed output.
 */
const HeadingSC = styled.h1<{ $level: HeadingLevel }>(({ theme, $level }) => ({
  margin: 0,
  ...chatHeadingText(theme, $level),
  '&:not(:first-child)': {
    paddingTop: $level <= 2 ? theme.spacing.small : theme.spacing.xsmall,
  },
}))

const simpleHeading = (level: HeadingLevel) =>
  function SimpleHeading({ children }: { children?: ReactNode }) {
    return (
      <HeadingSC
        as={`h${level}`}
        $level={level}
      >
        {children}
      </HeadingSC>
    )
  }

const simpleHeadingComponents = {
  h1: simpleHeading(1),
  h2: simpleHeading(2),
  h3: simpleHeading(3),
  h4: simpleHeading(4),
  h5: simpleHeading(5),
  h6: simpleHeading(6),
}

const InlineCodeSC = styled.code(({ theme }) => ({
  ...theme.partials.text.mono,
  fontSize: '0.9em',
  backgroundColor: theme.colors['fill-two'],
  padding: `0 ${theme.spacing.xxsmall}`,
  borderRadius: theme.borderRadiuses.medium,
  wordBreak: 'break-word',
}))

const ListSC = styled.ul(({ theme }) => ({
  margin: 0,
  ...chatListCss(theme, theme.spacing.xxsmall),
}))

const HrSC = styled.hr(({ theme }) => ({
  height: 1,
  backgroundColor: theme.colors.border,
  border: 0,
  margin: `${theme.spacing.xsmall} 0`,
  width: '100%',
}))

const TableWrapperSC = styled.div(({ theme }) => ({
  paddingTop: theme.spacing.xsmall,
  maxWidth: '100%',
  width: '100%',
  minWidth: 0,
}))

const TableSC = styled.table(() => ({
  borderCollapse: 'separate',
  borderSpacing: 0,
  width: '100%',
  maxWidth: '100%',
  tableLayout: 'fixed',
}))

const ThSC = styled.th(({ theme }) => ({
  padding: theme.spacing.small,
  textAlign: 'left',
  verticalAlign: 'top',
  backgroundColor: theme.colors['fill-one'],
  border: theme.borders['fill-two'],
  borderBottom: theme.borders.default,
  whiteSpace: 'normal',
  overflowWrap: 'anywhere',
  wordBreak: 'break-word',
  'tr:first-child &': {
    '&:first-child': { borderTopLeftRadius: theme.borderRadiuses.large },
    '&:last-child': { borderTopRightRadius: theme.borderRadiuses.large },
  },
  '&:not(:last-child)': { borderRight: 'none' },
  '&:not(:first-child)': { borderLeft: 'none' },
  '& code': {
    whiteSpace: 'pre-wrap',
    wordBreak: 'break-word',
  },
}))

const TdSC = styled.td(({ theme }) => ({
  backgroundColor:
    theme.mode === 'light'
      ? theme.colors['fill-one']
      : theme.colors['fill-zero-selected'],
  padding: `${theme.spacing.xsmall} ${theme.spacing.small}`,
  color: theme.colors['text-light'],
  textAlign: 'left',
  verticalAlign: 'top',
  border: theme.borders['fill-two'],
  borderBottom: theme.borders.default,
  borderTop: 'none',
  whiteSpace: 'normal',
  overflowWrap: 'anywhere',
  wordBreak: 'break-word',
  'tr:last-child &': {
    borderBottom: theme.borders['fill-two'],
    '&:first-child': { borderBottomLeftRadius: theme.borderRadiuses.large },
    '&:last-child': { borderBottomRightRadius: theme.borderRadiuses.large },
  },
  '&:not(:last-child)': { borderRight: 'none' },
  '&:not(:first-child)': { borderLeft: 'none' },
  '& code': {
    whiteSpace: 'pre-wrap',
    wordBreak: 'break-word',
  },
}))

const REMARK_PLUGINS: ComponentProps<typeof ReactMarkdown>['remarkPlugins'] = [
  remarkGfm,
]

// module-level, so the renderers keep their identity and React doesn't remount
// the rendered markdown on every render
const SIMPLIFIED_MARKDOWN_COMPONENTS: ComponentProps<
  typeof ReactMarkdown
>['components'] = {
  ...plrlChipComponents,
  ...plrlFileChipComponents,
  ...devboxFileChipComponents,
  ...simpleHeadingComponents,
  // Fenced code — inline, no language chrome (header was redundant).
  pre: ({ children }) => {
    // Extract language from the code element inside pre
    const codeChild = children as ReactElement<{
      className?: string
      children?: ReactNode
    }>
    const className = codeChild?.props?.className ?? ''
    const langMatch = /language-(\w+)/.exec(className)
    const language = langMatch?.[1]?.toLowerCase()
    const content = getLastStringChild(children) || ''

    return (
      <CodeBlockLabel
        language={language}
        content={content}
      />
    )
  },
  // Inline code renders simply
  code: ({ children, className }) => {
    // If it has a language class, it's inside a pre tag and handled above
    if (className) return <>{children}</>
    return <InlineCodeSC>{children}</InlineCodeSC>
  },
  p: ({ children }) => <ParagraphSC>{children}</ParagraphSC>,
  strong: ({ children }) => <strong>{children}</strong>,
  em: ({ children }) => <span>{children}</span>,
  a: DevboxMarkdownLink,
  ul: ({ children }) => <ListSC>{children}</ListSC>,
  ol: ({ children }) => <ListSC as="ol">{children}</ListSC>,
  li: ({ children }) => <li>{children}</li>,
  hr: () => <HrSC />,
  table: ({ children }) => (
    <TableWrapperSC>
      <TableSC>{children}</TableSC>
    </TableWrapperSC>
  ),
  th: ({ children }) => <ThSC>{children}</ThSC>,
  td: ({ children }) => <TdSC>{children}</TdSC>,
}
