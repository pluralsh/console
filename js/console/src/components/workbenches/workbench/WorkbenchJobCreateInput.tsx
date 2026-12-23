import {
  AddIcon,
  BookmarkAddIcon,
  Flex,
  ListBoxFooterPlus,
  ListBoxItem,
  Select,
  Tooltip,
  WorkbenchIcon,
} from '@pluralsh/design-system'
import type { ChatInputSimpleRef } from 'components/ai/chatbot/input/ChatInput'
import { withAttachmentHint } from 'components/ai/chatbot/input/ChatAttachments'
import {
  ChatInputSimple,
  ChatOptionPill,
} from 'components/ai/chatbot/input/ChatInput'
import { useAutofocusRef } from 'components/hooks/useAutofocusRef'
import { WorkbenchTemporaryCredentialButton } from 'components/temporary-credentials/WorkbenchTemporaryCredentialButton'
import { GqlError } from 'components/utils/Alert'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import {
  useCreateWorkbenchJobMutation,
  useWorkbenchesQuery,
  useWorkbenchPromptsQuery,
  useWorkbenchQuery,
  WorkbenchJobFragment,
  WorkbenchJobModelAttributes,
  type WorkbenchJobModesAttributes,
  WorkbenchPromptFragment,
  WorkbenchTinyFragment,
} from 'generated/graphql'
import capitalize from 'lodash/capitalize'
import groupBy from 'lodash/groupBy'
import isEmpty from 'lodash/isEmpty'
import type { ComponentProps } from 'react'
import { useEffect, useMemo, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import {
  getWorkbenchJobAbsPath,
  getWorkbenchSavedPromptCreateAbsPath,
} from 'routes/workbenchesRoutesConsts'
import styled, { useTheme } from 'styled-components'
import { mapExistingNodes } from 'utils/graphql'
import type { SavedPromptCreateRouteState } from './prompts/SavedPromptForm'
import { displaySavedPromptTitle } from './prompts/savedPromptDisplay'
import { WorkbenchStoredPromptMarkdown } from './WorkbenchStoredPromptMarkdown'
import { WorkbenchModelSelector } from './WorkbenchModelSelector'
import {
  WorkbenchPromptOptionsGroup,
  WorkbenchPromptSubmitButton,
} from './WorkbenchPromptControls'
import { useTransientWorkbenchPrompt } from './useTransientWorkbenchPrompt'
import {
  WorkbenchPromptOptionPills,
  WorkbenchPromptOptionsSelector,
} from './WorkbenchPromptModeSelector/WorkbenchPromptOptionsSelector'
import {
  defaultPromptModesFromWorkbench,
  modesAttributes,
} from './WorkbenchPromptModeSelector/workbenchPromptModes'
import { CaptionP } from 'components/utils/typography/Text'

const MAX_WIDTH = 924

export function WorkbenchJobCreateInput({
  workbenchId,
  flowId,
  setWorkbenchId,
  workbenchOptions,
  workbenchLoading,
  disabled = false,
  onCreated,
  placeholder = 'Send a job to your workbench.  Use / for skills and @ to mention clusters, services, stacks or repositories',
  wrapperStyles,
  bgColor,
  seedPrompt,
}: {
  workbenchId: Nullable<string>
  flowId?: Nullable<string>
  setWorkbenchId?: (id: Nullable<string>) => void
  workbenchOptions?: WorkbenchTinyFragment[]
  workbenchLoading: boolean
  disabled?: boolean
  onCreated?: (job: WorkbenchJobFragment) => void
  placeholder?: string
  wrapperStyles?: ComponentProps<typeof ChatInputSimple>['wrapperStyles']
  bgColor?: ComponentProps<typeof ChatInputSimple>['bgColor']
  seedPrompt?: string
}) {
  const navigate = useNavigate()
  const location = useLocation()
  const inputRef = useAutofocusRef<ChatInputSimpleRef>()
  const { prompt, promptSyncKey, setPrompt, setPromptSyncKey } =
    useTransientWorkbenchPrompt()
  const [promptModesState, setPromptModesState] = useState<{
    workbenchId: Nullable<string>
    modes: WorkbenchJobModesAttributes | null
  } | null>(null)
  const [attachments, setAttachments] = useState<File[]>([])
  // the live elevation (a fulfilled temporary credential request) to run the job under, set by its button
  const [elevationId, setElevationId] = useState<Nullable<string>>(null)
  const [selectedModelState, setSelectedModelState] = useState<{
    workbenchId: Nullable<string>
    model: Nullable<WorkbenchJobModelAttributes>
  }>({ workbenchId, model: null })
  const selectedModel =
    selectedModelState.workbenchId === workbenchId
      ? selectedModelState.model
      : null

  useEffect(() => {
    if (seedPrompt == null) return
    setPrompt(seedPrompt)
    setPromptSyncKey((key) => key + 1)
  }, [seedPrompt, setPrompt, setPromptSyncKey])

  const { data } = useWorkbenchQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
  })

  // user's choice for this workbench, falling back to the workbench defaults;
  // the defaults are a fresh object per call, kept stable by React Compiler memoization
  const promptModes =
    promptModesState && promptModesState.workbenchId === workbenchId
      ? promptModesState.modes
      : workbenchId
        ? (defaultPromptModesFromWorkbench(data?.workbench, workbenchId) ??
          null)
        : null
  const setPromptModes = (modes: WorkbenchJobModesAttributes | null) =>
    setPromptModesState({ workbenchId, modes })

  useEffect(() => {
    if (promptSyncKey > 0) inputRef.current?.focus()
  }, [inputRef, promptSyncKey])

  const [createWorkbenchJob, { loading, error }] =
    useCreateWorkbenchJobMutation({
      onCompleted: ({ createWorkbenchJob }) => {
        if (!createWorkbenchJob?.id) return
        setAttachments([])
        if (onCreated) {
          inputRef.current?.resetInput()
          setPrompt('')
          onCreated(createWorkbenchJob)
          return
        }
        if (workbenchId)
          navigate({
            pathname: getWorkbenchJobAbsPath({
              workbenchId,
              jobId: createWorkbenchJob.id,
            }),
            search: location.search,
          })
      },
      refetchQueries: ['WorkbenchJobs', 'RecentWorkbenchJobs'],
      awaitRefetchQueries: true,
    })

  const filesystemEnabled = !!data?.workbench?.filesystemEnabled

  const handleSelectSavedPrompt = (nextPrompt: string) => {
    setPrompt(nextPrompt)
    setPromptSyncKey((key) => key + 1)
  }

  const handleSubmitPrompt = (nextPrompt?: string) => {
    const trimmedPrompt = (nextPrompt ?? prompt).trim()
    if (!trimmedPrompt || !workbenchId) return
    setPrompt(trimmedPrompt)
    const promptModeAttributes = modesAttributes(promptModes)
    const modes =
      promptModeAttributes || selectedModel
        ? {
            ...(promptModeAttributes ?? {}),
            ...(selectedModel ? { model: selectedModel } : {}),
          }
        : undefined
    createWorkbenchJob({
      variables: {
        workbenchId,
        attributes: {
          prompt: trimmedPrompt,
          ...(flowId ? { flowId } : {}),
          ...(modes ? { modes } : {}),
          ...(filesystemEnabled && !isEmpty(attachments)
            ? { attachments }
            : {}),
          ...(elevationId ? { elevationId } : {}),
        },
      },
    })
  }

  if (workbenchLoading)
    return (
      <RectangleSkeleton
        $height={130}
        $width="100%"
        css={{ maxWidth: MAX_WIDTH }}
      />
    )

  return (
    <>
      {error && <GqlError error={error} />}
      <InputWrapperSC>
        <ChatInputSimple
          key={`workbench-job-create-prompt-${promptSyncKey}`}
          ref={inputRef}
          disabled={disabled}
          placeholder={
            filesystemEnabled ? withAttachmentHint(placeholder) : placeholder
          }
          initialValue={prompt}
          deserializePlrlInitialValue
          setValue={setPrompt}
          onSubmit={() => handleSubmitPrompt()}
          loading={loading}
          allowSubmit={!!prompt.trim() && !!workbenchId && !disabled}
          enableAutoComplete
          workbenchId={workbenchId}
          workbenchRepositorySource={data?.workbench}
          flowId={flowId}
          attachments={attachments}
          onAttachmentsChange={filesystemEnabled ? setAttachments : undefined}
          submitButton={
            <WorkbenchPromptSubmitButton
              loading={loading}
              disabled={!prompt.trim() || !workbenchId || disabled || loading}
              onClick={() => handleSubmitPrompt()}
            />
          }
          options={
            <WorkbenchPromptOptionsGroup>
              <WorkbenchPromptOptionsSelector
                workbenchId={workbenchId}
                value={promptModes}
                onChange={setPromptModes}
                disabled={disabled || loading}
                workbenchModes={data?.workbench?.modes}
                onAttachFiles={
                  filesystemEnabled
                    ? () => inputRef.current?.openFilePicker()
                    : undefined
                }
              />
              <WorkbenchModelSelector
                value={selectedModel}
                onChange={(model) =>
                  setSelectedModelState({ workbenchId, model })
                }
                disabled={disabled || loading}
              />
              <WorkbenchPromptOptionPills
                value={promptModes}
                onChange={setPromptModes}
                workbenchModes={data?.workbench?.modes}
              />
              {workbenchId && (
                <WorkbenchSavedPrompts
                  workbenchId={workbenchId}
                  disabled={loading}
                  currentPrompt={prompt}
                  onSelectPrompt={handleSelectSavedPrompt}
                />
              )}
              <WorkbenchTemporaryCredentialButton
                elevationId={elevationId}
                onElevationChange={setElevationId}
                disabled={disabled || loading}
              />
              {setWorkbenchId && (
                <WorkbenchPillSelector
                  workbenchId={workbenchId}
                  setWorkbenchId={setWorkbenchId}
                  workbenchOptions={workbenchOptions}
                />
              )}
            </WorkbenchPromptOptionsGroup>
          }
          wrapperStyles={{ maxWidth: MAX_WIDTH, ...wrapperStyles }}
          bgColor={bgColor}
        />
      </InputWrapperSC>
    </>
  )
}

function WorkbenchPillSelector({
  workbenchId,
  setWorkbenchId,
  workbenchOptions,
}: {
  workbenchId: Nullable<string>
  setWorkbenchId: (id: Nullable<string>) => void
  workbenchOptions?: WorkbenchTinyFragment[]
}) {
  const [isOpen, setIsOpen] = useState(false)
  const { data, loading } = useWorkbenchesQuery({
    fetchPolicy: 'cache-and-network',
    skip: !!workbenchOptions,
  })
  const workbenches = useMemo(
    () => workbenchOptions ?? mapExistingNodes(data?.workbenches),
    [data, workbenchOptions]
  )
  const selectedWorkbench = workbenches.find((w) => w.id === workbenchId)
  const loaded = !!workbenchOptions || !!data

  // clear a persisted id that no longer maps to an existing workbench
  useEffect(() => {
    if (loaded && workbenchId && !selectedWorkbench) setWorkbenchId(null)
  }, [loaded, workbenchId, selectedWorkbench, setWorkbenchId])

  return (
    <Select
      transparent
      isOpen={isOpen}
      onOpenChange={setIsOpen}
      width={240}
      placement="left"
      label="Select workbench"
      isDisabled={loaded && !workbenches.length}
      selectedKey={workbenchId ?? ''}
      onSelectionChange={(key) => setWorkbenchId(key ? `${key}` : null)}
      triggerButton={
        <ChatOptionPill
          isOpen={isOpen}
          css={{ height: 32 }}
        >
          <WorkbenchIcon size={12} />
          {!loaded && loading ? (
            <RectangleSkeleton
              $bright
              $width={75}
            />
          ) : (
            <span>{selectedWorkbench?.name ?? 'Select workbench'}</span>
          )}
        </ChatOptionPill>
      }
    >
      {workbenches.map(({ id, name }) => (
        <ListBoxItem
          key={id}
          label={name}
          leftContent={<WorkbenchIcon size={12} />}
        />
      ))}
    </Select>
  )
}

const SAVED_PROMPTS_PANEL_WIDTH = 460

function WorkbenchSavedPrompts({
  workbenchId,
  disabled,
  currentPrompt,
  onSelectPrompt,
}: {
  workbenchId: string
  disabled: boolean
  currentPrompt: string
  onSelectPrompt: (prompt: string) => void
}) {
  const navigate = useNavigate()
  const theme = useTheme()
  const [isOpen, setIsOpen] = useState(false)

  const { data, loading } = useWorkbenchPromptsQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
  })

  const prompts = useMemo(
    () => mapExistingNodes(data?.workbench?.prompts),
    [data]
  )

  const promptsById = useMemo(
    () => new Map(prompts.map((prompt) => [prompt.id, prompt])),
    [prompts]
  )

  const groupedPrompts = useMemo(
    () => groupSavedPromptsByCategory(prompts),
    [prompts]
  )

  return (
    <Select
      transparent
      isOpen={isOpen}
      onOpenChange={setIsOpen}
      selectedKey=""
      label="Saved prompts"
      width={SAVED_PROMPTS_PANEL_WIDTH}
      maxHeight={360}
      placement="left"
      isDisabled={disabled || (loading && !data)}
      onSelectionChange={(key) => {
        const savedPrompt = key ? promptsById.get(`${key}`) : null
        if (!savedPrompt?.prompt?.trim()) return

        onSelectPrompt(savedPrompt.prompt)
        setIsOpen(false)
      }}
      triggerButton={
        <ChatOptionPill
          isOpen={isOpen}
          showArrow={false}
          disabled={disabled}
          fillLevel={1}
          aria-label="Saved prompts"
          css={{
            width: 32,
            height: 32,
            justifyContent: 'center',
            padding: 0,
            borderRadius: '50%',
            flexShrink: 0,
          }}
        >
          <BookmarkAddIcon size={12} />
        </ChatOptionPill>
      }
      dropdownFooterFixed={
        <ListBoxFooterPlus
          leftContent={
            <AddIcon
              size={16}
              color="text-primary-accent"
            />
          }
          onClick={() => {
            setIsOpen(false)
            const trimmedPrompt = currentPrompt.trim()
            navigate(getWorkbenchSavedPromptCreateAbsPath(workbenchId), {
              state: trimmedPrompt
                ? ({
                    prompt: trimmedPrompt,
                  } satisfies SavedPromptCreateRouteState)
                : undefined,
            })
          }}
        >
          New prompt
        </ListBoxFooterPlus>
      }
    >
      {isEmpty(groupedPrompts) ? (
        <ListBoxItem
          key="empty"
          label="No saved prompts yet"
          disabled
        />
      ) : (
        groupedPrompts.flatMap(([category, categoryPrompts]) => [
          <SavedPromptCategoryHeader
            key={`category:${category}`}
            category={category}
          />,
          ...categoryPrompts.map((savedPrompt) => {
            const title = displaySavedPromptTitle(savedPrompt.title)
            const prompt = savedPrompt.prompt ?? ''

            return (
              <Tooltip
                key={savedPrompt.id}
                textValue={title}
                referenceRole={false}
                placement="right"
                arrow={true}
                offset={theme.spacingPx.xxsmall}
                style={{
                  width: SAVED_PROMPTS_PANEL_WIDTH,
                  boxSizing: 'border-box',
                  padding: theme.spacing.medium,
                  pointerEvents: 'none',
                }}
                label={
                  <Flex
                    direction="column"
                    gap="small"
                    width="100%"
                  >
                    <div
                      css={{
                        ...theme.partials.text.body2,
                        color: theme.colors.text,
                      }}
                    >
                      {title}
                    </div>
                    <SavedPromptTooltipPromptSC>
                      <WorkbenchStoredPromptMarkdown
                        text={prompt}
                        density="jobCard"
                        clampLines={5}
                        promptColor="text-xlight"
                      />
                    </SavedPromptTooltipPromptSC>
                    <CaptionP css={{ color: theme.colors['text-xlight'] }}>
                      Category: {capitalize(category)}
                    </CaptionP>
                  </Flex>
                }
              >
                <ListBoxItem
                  label={title}
                  description={
                    <WorkbenchStoredPromptMarkdown
                      text={prompt}
                      density="jobCard"
                      clampLines={1}
                      promptColor="text-xlight"
                    />
                  }
                  textValue={title}
                  css={{
                    width: '100%',
                    '.center-content': {
                      flex: 1,
                      minWidth: 0,
                      width: 'auto',
                      maxWidth: '100%',
                    },
                    '.description': {
                      minWidth: 0,
                      overflow: 'hidden',
                    },
                  }}
                />
              </Tooltip>
            )
          }),
        ])
      )}
    </Select>
  )
}

function SavedPromptCategoryHeader({ category }: { category: string }) {
  const theme = useTheme()

  return (
    <ListBoxItem
      label={category}
      disabled
      textValue=""
      css={{
        paddingTop: theme.spacing.small,
        paddingBottom: theme.spacing.small,
        cursor: 'default',
        pointerEvents: 'none',
        '&:hover': { backgroundColor: 'transparent' },
        '.label': {
          ...theme.partials.text.overline,
          color: theme.colors['text-xlight'],
        },
      }}
    />
  )
}

function groupSavedPromptsByCategory(prompts: WorkbenchPromptFragment[]) {
  const grouped = groupBy(prompts, (prompt) => prompt.category)

  return Object.entries(grouped)
    .sort(([leftCategory], [rightCategory]) =>
      leftCategory.localeCompare(rightCategory)
    )
    .map(
      ([category, categoryPrompts]) =>
        [
          category,
          [...categoryPrompts].sort(
            (left, right) =>
              new Date(right.insertedAt ?? 0).getTime() -
              new Date(left.insertedAt ?? 0).getTime()
          ),
        ] as const
    )
}

const InputWrapperSC = styled.div({
  position: 'relative',
  width: '100%',
})
const SavedPromptTooltipPromptSC = styled.div(({ theme }) => ({
  backgroundColor:
    theme.mode === 'light'
      ? theme.colors['fill-zero']
      : theme.colors['fill-three'],
  borderRadius: theme.borderRadiuses.medium,
  padding: theme.spacing.small,
  minWidth: 0,
  overflow: 'hidden',
}))
