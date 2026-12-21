import {
  DevboxAgentType,
  DevboxContentBlockType,
  DevboxEntityType,
} from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import { describeThreadError } from './devboxErrors'

describe('Antigravity billing errors', () => {
  const agent = DevboxAgentType.Agy
  const warning = {
    type: DevboxEntityType.AgentMessage,
    settled: true,
    message: {
      content: [
        {
          __typename: 'DevboxTextContent' as const,
          type: DevboxContentBlockType.Text,
          text: '\n⚠ request failed (code 403): {"error":"Forbidden","message":"invalid or expired token"}\n',
        },
      ],
    },
  }

  it('never offers an automatic billing switch for personal account or key failures', () => {
    for (const [billing, recovery] of [
      ['subscription', 'Google sign-in'],
      ['api_key', 'Relink'],
    ]) {
      expect(describeThreadError({ agent, billing }, warning)).toMatchObject({
        message: expect.stringContaining(recovery),
        actions: billing === 'subscription' ? ['googleLogin'] : [],
      })
    }
  })

  it('explains a Nexus warning even when the CLI ends the turn normally', () => {
    expect(describeThreadError({ agent }, warning)).toMatchObject({
      title: expect.stringContaining('Plural AI proxy'),
      message: expect.stringContaining('credentials'),
      actions: [],
    })
    expect(
      describeThreadError({ agent }, { ...warning, settled: false })
    ).toBeNull()
    expect(
      describeThreadError(
        { agent },
        { ...warning, type: DevboxEntityType.UserMessage }
      )
    ).toBeNull()
    expect(
      describeThreadError({ agent: DevboxAgentType.Codex }, warning)
    ).toBeNull()
  })

  it('distinguishes Google key errors from other invalid requests', () => {
    const thread = { agent, billing: 'api_key' }
    const failed = (detail: string) => ({
      ...warning,
      message: {
        content: [
          {
            ...warning.message.content[0],
            text: `\n⚠ agent executor error: generating and executing: Error ${detail}\n`,
          },
        ],
      },
    })
    for (const detail of [
      '400, Message: API key not valid. Please pass a valid API key., Status: INVALID_ARGUMENT, Details: [map[reason:API_KEY_INVALID]]',
      '403, Message: Forbidden, Status: PERMISSION_DENIED, Details: []',
    ]) {
      expect(describeThreadError(thread, failed(detail))).toMatchObject({
        message: expect.stringContaining('Relink'),
        actions: [],
      })
    }
    expect(
      describeThreadError(
        thread,
        failed('400, Message: Missing input, Status: INVALID_ARGUMENT')
      )
    ).toBeNull()
    expect(
      describeThreadError(
        thread,
        failed('429, Message: Retry later, Status: RESOURCE_EXHAUSTED')
      )
    ).toMatchObject({
      title: 'Gemini API quota reached',
      actions: [],
    })
  })

  it('recognizes a warning after a partial answer', () => {
    const block = warning.message.content[0]
    const message = { content: [{ ...block, text: 'Partial response' }, block] }
    expect(
      describeThreadError({ agent }, { ...warning, message })?.actions
    ).toEqual([])
  })

  it('handles nested daemon errors and flat reasons without offering another plan', () => {
    for (const error of [
      { detail: { reason: 'ERROR_REASON_AGENT_AUTH_FAILED' } },
      { reason: 'PLAN_LIMIT_REACHED' },
    ]) {
      expect(describeThreadError({ agent, error })).toMatchObject({
        title: expect.stringContaining('Plural AI proxy'),
        actions: [],
      })
    }
  })
})
