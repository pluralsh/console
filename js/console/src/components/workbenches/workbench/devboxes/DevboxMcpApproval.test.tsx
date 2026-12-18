import { MockedProvider, MockedResponse } from '@apollo/client/testing'
import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen } from '@testing-library/react'
import {
  DevboxElicitationAction,
  DevboxInteractionFragment,
  DevboxInteractionKind,
  DevboxInteractionState,
  WorkbenchMcpApprovalDelivery,
  WorkbenchMcpApprovalStatus,
} from 'generated/graphql'
import { WorkbenchMcpApprovalDocument } from 'generated/graphql-documents'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { DevboxInteractionCard } from './DevboxInteractionCard'

const WORKBENCH_ID = '11111111-1111-1111-1111-111111111111'
const APPROVAL_ID = '22222222-2222-2222-2222-222222222222'

const approvalMock = (
  status: WorkbenchMcpApprovalStatus,
  outcome: Record<string, unknown> = {}
): MockedResponse => ({
  request: {
    query: WorkbenchMcpApprovalDocument,
    variables: { id: APPROVAL_ID },
  },
  result: {
    data: {
      workbenchMcpApproval: {
        __typename: 'WorkbenchMcpApproval',
        id: APPROVAL_ID,
        tool: 'kubernetes_delete',
        arguments: { name: 'api', namespace: 'prod' },
        explanation: 'the stuck pod blocks the rollout',
        status,
        delivery: WorkbenchMcpApprovalDelivery.Inline,
        result: null,
        error: null,
        decidedAt: null,
        expiresAt: null,
        executedAt: null,
        deliveredAt: null,
        deliveryError: null,
        insertedAt: null,
        updatedAt: null,
        ...outcome,
        workbench: { __typename: 'Workbench', id: WORKBENCH_ID, name: 'wb' },
        thread: null,
        user: {
          __typename: 'User',
          id: 'u1',
          name: 'agent user',
          email: 'a@b.c',
          profile: null,
        },
        approver: null,
        instance: null,
      },
    },
  },
})

const renderCard = (
  status: WorkbenchMcpApprovalStatus,
  outcome: Record<string, unknown> = {},
  interaction: Partial<DevboxInteractionFragment> = {}
) => {
  const onRespond = vi.fn()
  render(
    <MockedProvider mocks={[approvalMock(status, outcome)]}>
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <DevboxInteractionCard
            interaction={{
              id: 'i1',
              externalId: 'ext',
              kind: DevboxInteractionKind.McpApproval,
              state: DevboxInteractionState.Pending,
              title: 'Approve kubernetes_delete',
              message: 'delete pod prod/api (it is harmless)',
              mcpApprovalId: APPROVAL_ID,
              ...interaction,
            }}
            onRespond={onRespond}
          />
        </ThemeProvider>
      </MemoryRouter>
    </MockedProvider>
  )
  return onRespond
}

describe('DevboxMcpApproval', () => {
  it("shows console's record instead of the box's message, and approves or denies it", async () => {
    const onRespond = renderCard(WorkbenchMcpApprovalStatus.Pending)
    expect(
      await screen.findByText('the stuck pod blocks the rollout')
    ).toBeTruthy()
    // one header: the card's title, not a second one for the tool
    expect(screen.getAllByText(/kubernetes_delete/)).toHaveLength(1)
    expect(screen.getByText('Approve kubernetes_delete')).toBeTruthy()
    expect(screen.queryByText(/it is harmless/)).toBeNull()
    expect(screen.queryByText('Submit')).toBeNull()
    expect(
      screen.getByRole('link', { name: /Open in Plural/ }).getAttribute('href')
    ).toBe(`/workbenches/${WORKBENCH_ID}/mcp-approvals/${APPROVAL_ID}`)

    fireEvent.click(screen.getByRole('button', { name: 'Approve' }))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Accept,
      content: JSON.stringify({ approve: true }),
    })
    fireEvent.click(screen.getByRole('button', { name: 'Deny' }))
    expect(onRespond).toHaveBeenLastCalledWith({
      action: DevboxElicitationAction.Decline,
    })
  })

  it("shows an approved call's outcome once console has run it", async () => {
    renderCard(WorkbenchMcpApprovalStatus.Approved, {
      executedAt: '2026-12-06T00:00:00Z',
      result: 'pod "api" deleted',
      delivery: WorkbenchMcpApprovalDelivery.Async,
      deliveredAt: '2026-12-06T00:00:01Z',
    })
    expect(await screen.findByText('pod "api" deleted')).toBeTruthy()
    expect(
      screen.getByText('The outcome was sent to the devbox session')
    ).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Approve' })).toBeNull()
  })

  it('shows the status instead of buttons once decided', async () => {
    renderCard(WorkbenchMcpApprovalStatus.Denied)
    expect(await screen.findByText('denied')).toBeTruthy()
    expect(screen.queryByRole('button', { name: 'Approve' })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Deny' })).toBeNull()
  })

  it("shows one header and one status once decided, not the interaction's and the approval's", async () => {
    renderCard(
      WorkbenchMcpApprovalStatus.Denied,
      {},
      {
        state: DevboxInteractionState.Answered,
        answeredBy: {
          __typename: 'User',
          id: 'u2',
          name: 'Approver',
          email: 'x@y.z',
        },
      }
    )
    expect(await screen.findByText('denied')).toBeTruthy()
    expect(screen.getAllByText(/kubernetes_delete/)).toHaveLength(1)
    expect(screen.queryByText(/answered by/)).toBeNull()
  })
})
