import { render, screen, cleanup, fireEvent } from '@testing-library/react'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import { SavedPromptForm } from 'components/workbenches/workbench/prompts/SavedPromptForm'

import { WorkbenchJobCreateInput } from 'components/workbenches/workbench/WorkbenchJobCreateInput'

const queryState = vi.hoisted(() => {
  // a new object per call, like a network refetch returns
  const makeData = ({ title = 'Existing title', budget = true } = {}) => ({
    workbench: {
      id: 'wb',
      modes: budget ? { budget: { tokens: 1000 } } : {},
      prompts: {
        edges: [
          {
            node: {
              id: 'prompt',
              title,
              prompt: 'Existing instruction',
              category: 'Infra',
            },
          },
          {
            node: {
              id: 'other-prompt',
              title: 'Other title',
              prompt: 'Other instruction',
              category: 'Ops',
            },
          },
        ],
      },
    },
  })

  return {
    promptsAvailable: true,
    makeData,
    data: makeData(),
    savedPromptId: 'prompt',
    updates: [] as unknown[],
  }
})

vi.mock('@pluralsh/design-system', () => ({
  Button: ({ children, onClick, disabled }: any) => (
    <button
      onClick={onClick}
      disabled={disabled}
    >
      {children}
    </button>
  ),
  EmptyState: 'div',
  Flex: ({ children }: any) => <div>{children}</div>,
  FormField: ({ children }: any) => <div>{children}</div>,
  Input: ({ value, onChange, placeholder }: any) => (
    <input
      value={value}
      onChange={onChange}
      placeholder={placeholder}
    />
  ),
  ReturnIcon: 'span',
  useSetBreadcrumbs: () => {},
}))
vi.mock('components/utils/Alert', () => ({ GqlError: 'div' }))
vi.mock('components/utils/SimpleToastContext', () => ({
  useSimpleToast: () => ({ popToast: () => {} }),
}))
// a placeholder of its own: a bare 'div' would get the skeleton's styled props ($width, $height) as DOM attributes
vi.mock('components/utils/SkeletonLoaders', () => ({
  RectangleSkeleton: () => <div data-testid="skeleton" />,
}))
vi.mock('components/utils/table/StackedText', () => ({
  StackedText: () => null,
}))
vi.mock('components/workbenches/workbench/Workbench', () => ({
  getWorkbenchBreadcrumbs: () => [],
}))
vi.mock(
  'components/workbenches/workbench/create-edit/WorkbenchCreateOrEdit',
  () => ({ FormCardSC: 'div', StickyActionsFooterSC: 'div' })
)
vi.mock('react-router-dom', () => ({
  useNavigate: () => () => {},
  useLocation: () => ({}),
  useParams: () => ({
    workbenchId: 'wb',
    savedPromptId: queryState.savedPromptId,
  }),
}))
vi.mock('generated/graphql', () => ({
  useCreateWorkbenchJobMutation: () => [vi.fn(), {}],
  useWorkbenchQuery: () => ({ data: queryState.data, loading: false }),
  useWorkbenchPromptsQuery: () => ({
    data: queryState.promptsAvailable ? queryState.data : undefined,
    loading: !queryState.promptsAvailable,
  }),
  useCreateWorkbenchPromptMutation: () => [vi.fn(), {}],
  useUpdateWorkbenchPromptMutation: (opts: any) => [
    () => queryState.updates.push(opts.variables),
    {},
  ],
}))
vi.mock('components/ai/chatbot/input/ChatAttachments', () => ({
  withAttachmentHint: (s: string) => s,
}))
vi.mock('components/ai/chatbot/input/ChatInput', () => ({
  ChatOptionPill: 'div',
  ChatInputSimple: ({ options }: any) => options.props.children[0],
}))
vi.mock(
  'components/temporary-credentials/WorkbenchTemporaryCredentialButton',
  () => ({ WorkbenchTemporaryCredentialButton: () => null })
)
vi.mock('components/hooks/useAutofocusRef', () => ({
  useAutofocusRef: () => ({ current: null }),
}))
vi.mock(
  'components/workbenches/workbench/WorkbenchStoredPromptMarkdown',
  () => ({ WorkbenchStoredPromptMarkdown: 'div' })
)
vi.mock('components/workbenches/workbench/WorkbenchModelSelector', () => ({
  WorkbenchModelSelector: 'div',
}))
vi.mock('components/workbenches/workbench/WorkbenchPromptControls', () => ({
  WorkbenchPromptOptionsGroup: 'div',
  WorkbenchPromptSubmitButton: 'button',
}))
vi.mock('components/workbenches/workbench/useTransientWorkbenchPrompt', () => ({
  useTransientWorkbenchPrompt: () => ({
    prompt: '',
    promptSyncKey: 0,
    setPrompt: () => {},
    setPromptSyncKey: () => {},
  }),
}))
vi.mock(
  'components/workbenches/workbench/WorkbenchPromptModeSelector/WorkbenchPromptOptionsSelector',
  async () => {
    const { updateBudgetModes } = await import(
      'components/workbenches/workbench/WorkbenchPromptModeSelector/workbenchPromptModes'
    )
    return {
      WorkbenchPromptOptionPills: 'div',
      WorkbenchPromptOptionsSelector: ({ value, onChange }: any) => (
        <button onClick={() => onChange(updateBudgetModes(value, undefined))}>
          {value?.budget ? 'Limit on' : 'Limit off'}
        </button>
      ),
    }
  }
)
beforeEach(() => {
  queryState.promptsAvailable = true
  queryState.data = queryState.makeData()
  queryState.savedPromptId = 'prompt'
  queryState.updates = []
})
afterEach(cleanup)
it('loads a saved prompt when query data is already cached on mount', () => {
  const { rerender } = render(<SavedPromptForm mode="edit" />)
  expect(
    screen
      .getByPlaceholderText('e.g. Summarize recent customer feedback')
      .getAttribute('value')
  ).toBe('Existing title')
  expect(
    screen
      .getByPlaceholderText(
        'Ask the agent use an integrated tool or service on your cluster'
      )
      .getAttribute('value')
  ).toBe('Existing instruction')
  expect(
    screen.getByPlaceholderText('e.g. Development, Infra').getAttribute('value')
  ).toBe('Infra')
  const title = screen.getByPlaceholderText(
    'e.g. Summarize recent customer feedback'
  )
  fireEvent.change(title, { target: { value: 'Edited title' } })
  rerender(<SavedPromptForm mode="edit" />)
  expect(title.getAttribute('value')).toBe('Edited title')
})

it('loads a saved prompt when query data arrives after mount', () => {
  queryState.promptsAvailable = false
  const { rerender } = render(<SavedPromptForm mode="edit" />)
  queryState.promptsAvailable = true
  rerender(<SavedPromptForm mode="edit" />)
  expect(
    screen
      .getByPlaceholderText('e.g. Summarize recent customer feedback')
      .getAttribute('value')
  ).toBe('Existing title')
})

it('drops edits when the route switches to another saved prompt', () => {
  const { rerender } = render(<SavedPromptForm mode="edit" />)
  const title = screen.getByPlaceholderText(
    'e.g. Summarize recent customer feedback'
  )
  fireEvent.change(title, { target: { value: 'Edited title' } })
  // same mounted form, new route param (e.g. browser history between prompts)
  queryState.savedPromptId = 'other-prompt'
  rerender(<SavedPromptForm mode="edit" />)
  expect(title.getAttribute('value')).toBe('Other title')

  fireEvent.change(title, { target: { value: 'Other edited' } })
  fireEvent.click(screen.getByText('Save'))
  expect(queryState.updates).toEqual([
    expect.objectContaining({
      id: 'other-prompt',
      attributes: expect.objectContaining({
        title: 'Other edited',
        prompt: 'Other instruction',
      }),
    }),
  ])
})

it('keeps saved prompt edits when the query refetches', () => {
  const { rerender } = render(<SavedPromptForm mode="edit" />)
  const title = screen.getByPlaceholderText(
    'e.g. Summarize recent customer feedback'
  )
  fireEvent.change(title, { target: { value: 'Edited title' } })
  queryState.data = queryState.makeData({ title: 'Refetched title' })
  rerender(<SavedPromptForm mode="edit" />)
  expect(title.getAttribute('value')).toBe('Edited title')
})

it('follows refetched workbench defaults until the user picks modes', () => {
  const { rerender } = render(
    <WorkbenchJobCreateInput
      workbenchId="wb"
      workbenchLoading={false}
    />
  )
  expect(screen.queryByText('Limit on')).not.toBeNull()
  queryState.data = queryState.makeData({ budget: false })
  rerender(
    <WorkbenchJobCreateInput
      workbenchId="wb"
      workbenchLoading={false}
    />
  )
  expect(screen.queryByText('Limit off')).not.toBeNull()
})

it('keeps the user-picked modes when workbench defaults refetch', () => {
  const { rerender } = render(
    <WorkbenchJobCreateInput
      workbenchId="wb"
      workbenchLoading={false}
    />
  )
  fireEvent.click(screen.getByText('Limit on'))
  queryState.data = queryState.makeData()
  rerender(
    <WorkbenchJobCreateInput
      workbenchId="wb"
      workbenchLoading={false}
    />
  )
  expect(screen.queryByText('Limit off')).not.toBeNull()
})

it('allows clearing a workbench default budget', () => {
  render(
    <WorkbenchJobCreateInput
      workbenchId="wb"
      workbenchLoading={false}
    />
  )
  fireEvent.click(screen.getByText('Limit on'))
  expect(screen.queryByText('Limit off')).not.toBeNull()
})
