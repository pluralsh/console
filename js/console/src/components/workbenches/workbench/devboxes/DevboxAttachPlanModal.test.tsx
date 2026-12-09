import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { SimpleToastProvider } from 'components/utils/SimpleToastContext'
import { AgentCredentialKind, DevboxAgentType } from 'generated/graphql'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { AgentCredentialsApi } from './devboxCredentials'
import { DevboxAttachPlanModal } from './DevboxAttachPlanModal'

const switchBilling = vi.fn().mockResolvedValue(undefined)
vi.mock('./devboxCredentials', async (importOriginal) => ({
  ...(await importOriginal<typeof import('./devboxCredentials')>()),
  useSwitchBilling: () => switchBilling,
}))

const TOKEN = `sk-ant-oat01-${'x'.repeat(40)}`

describe('DevboxAttachPlanModal', () => {
  it("links the agent's plan, then switches the instance onto it", async () => {
    const link = vi.fn().mockResolvedValue(undefined)
    const onClose = vi.fn()
    const api = {
      credentials: [],
      loading: false,
      link,
      remove: vi.fn(),
      setDefaultBilling: vi.fn(),
    } as unknown as AgentCredentialsApi

    render(
      <ThemeProvider theme={styledThemeDark}>
        <SimpleToastProvider>
          <div id={styledThemeDark.portals.default.id} />
          <DevboxAttachPlanModal
            instanceId="inst-1"
            agent={DevboxAgentType.Claude}
            api={api}
            onClose={onClose}
          />
        </SimpleToastProvider>
      </ThemeProvider>
    )

    expect(
      await screen.findByRole('heading', {
        level: 1,
        name: 'Attach your Claude plan',
      })
    ).toBeTruthy()
    fireEvent.change(screen.getByPlaceholderText('sk-ant-oat01-…'), {
      target: { value: TOKEN },
    })
    fireEvent.click(screen.getByRole('button', { name: 'Save' }))

    await waitFor(() =>
      expect(link).toHaveBeenCalledWith({
        kind: AgentCredentialKind.ClaudeOauthToken,
        secret: TOKEN,
      })
    )
    await waitFor(() =>
      expect(switchBilling).toHaveBeenCalledWith(
        'inst-1',
        DevboxAgentType.Claude,
        'subscription'
      )
    )
    await waitFor(() => expect(onClose).toHaveBeenCalled())
  })
})
