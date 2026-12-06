import { WorkbenchMcpApprovalStatus } from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import { mcpApprovalPollInterval } from './WorkbenchMcpApprovalDetails'

const thread = { __typename: 'DevboxThread' as const, id: 't1' }
const at = '2026-12-06T00:00:00Z'

describe('mcpApprovalPollInterval', () => {
  it('polls while pending or running', () => {
    expect(
      mcpApprovalPollInterval({ status: WorkbenchMcpApprovalStatus.Pending })
    ).toBeGreaterThan(0)
    expect(
      mcpApprovalPollInterval({ status: WorkbenchMcpApprovalStatus.Approved })
    ).toBeGreaterThan(0)
  })

  it('keeps polling a thread-backed approval until its outcome is delivered', () => {
    const ran = {
      status: WorkbenchMcpApprovalStatus.Approved,
      executedAt: at,
      thread,
    }
    expect(mcpApprovalPollInterval(ran)).toBeGreaterThan(0)
    expect(mcpApprovalPollInterval({ ...ran, deliveredAt: at })).toBe(0)
    expect(
      mcpApprovalPollInterval({
        status: WorkbenchMcpApprovalStatus.Denied,
        thread,
      })
    ).toBeGreaterThan(0)
  })

  it('stops for a thread-backed approval that expired or failed to deliver', () => {
    expect(
      mcpApprovalPollInterval({
        status: WorkbenchMcpApprovalStatus.Expired,
        thread,
      })
    ).toBe(0)
    expect(
      mcpApprovalPollInterval({
        status: WorkbenchMcpApprovalStatus.Denied,
        thread,
        deliveryError: 'the thread is closed',
      })
    ).toBe(0)
  })

  it('stops once an approval without a thread is settled', () => {
    expect(
      mcpApprovalPollInterval({
        status: WorkbenchMcpApprovalStatus.Approved,
        executedAt: at,
      })
    ).toBe(0)
    expect(
      mcpApprovalPollInterval({ status: WorkbenchMcpApprovalStatus.Expired })
    ).toBe(0)
  })
})
