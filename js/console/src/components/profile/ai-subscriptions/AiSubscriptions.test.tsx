import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { AgentCredentialsApi } from 'components/workbenches/workbench/devboxes/devboxCredentials'
import { SimpleToastProvider } from 'components/utils/SimpleToastContext'
import { AgentCredentialKind } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { AiSubscriptionsView } from './AiSubscriptions'

const renderView = () => {
  const link = vi.fn().mockResolvedValue(undefined)
  const api = {
    credentials: [],
    loading: false,
    error: undefined,
    link,
    remove: vi.fn(),
    setDefaultBilling: vi.fn(),
  } as unknown as AgentCredentialsApi
  render(
    <ThemeProvider theme={styledThemeDark}>
      <SimpleToastProvider>
        <AiSubscriptionsView api={api} />
      </SimpleToastProvider>
    </ThemeProvider>
  )
  return link
}

const TOKEN = `sk-ant-oat01-${'x'.repeat(40)}`

describe('AiSubscriptions', () => {
  it('drops wrapped whitespace from a pasted Claude token, and can reveal it', async () => {
    const link = renderView()
    const input = screen.getByPlaceholderText('sk-ant-oat01-…')
    expect(input.getAttribute('type')).toBe('password')

    fireEvent.change(input, {
      target: { value: `${TOKEN.slice(0, 20)}\n  ${TOKEN.slice(20)}\n` },
    })
    expect((input as HTMLInputElement).value).toBe(TOKEN)

    fireEvent.click(screen.getAllByRole('button', { name: 'Reveal' })[0])
    expect(input.getAttribute('type')).toBe('text')

    fireEvent.click(screen.getAllByRole('button', { name: 'Save' })[0])
    await waitFor(() =>
      expect(link).toHaveBeenCalledWith({
        kind: AgentCredentialKind.ClaudeOauthToken,
        secret: TOKEN,
      })
    )
  })

  it('links a masked Gemini key without marking it as a default and clears the input', async () => {
    const link = renderView()
    fireEvent.click(screen.getByRole('button', { name: 'Gemini' }))
    const field = screen.getByPlaceholderText(
      'Google AI Studio API key'
    ) as HTMLInputElement
    const save = screen.getByRole('button', { name: 'Link Gemini key' })
    expect(field.type).toBe('password')
    expect(save.hasAttribute('disabled')).toBe(true)
    const key = 'x'.repeat(36)
    fireEvent.change(field, { target: { value: key } })
    fireEvent.click(save)
    await waitFor(() =>
      expect(link).toHaveBeenCalledWith({
        kind: AgentCredentialKind.GeminiApiKey,
        secret: key,
      })
    )
    await waitFor(() => expect(field.value).toBe(''))
  })

  it('takes Codex auth.json through a file drop', async () => {
    const link = renderView()
    fireEvent.click(screen.getByRole('button', { name: 'ChatGPT' }))
    const json = JSON.stringify({
      auth_mode: 'chatgpt',
      tokens: { access_token: 'a', refresh_token: 'r' },
    })
    const file = new File([json], 'auth.json', { type: 'application/json' })
    const input = document.querySelector(
      'input[type="file"]'
    ) as HTMLInputElement
    expect(input).toBeTruthy()

    fireEvent.change(input, { target: { files: [file] } })
    expect(await screen.findByText('auth.json')).toBeTruthy()

    const save = screen.getByRole('button', { name: 'Save' })
    await waitFor(() => expect(save.hasAttribute('disabled')).toBe(false))
    fireEvent.click(save)
    await waitFor(() =>
      expect(link).toHaveBeenCalledWith({
        kind: AgentCredentialKind.CodexChatgptAuth,
        secret: json,
      })
    )
  })
})
