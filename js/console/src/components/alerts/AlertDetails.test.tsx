import { MockedProvider, MockedResponse } from '@apollo/client/testing'
import { BreadcrumbsProvider, styledThemeDark } from '@pluralsh/design-system'
import { render, screen } from '@testing-library/react'
import {
  AlertParent,
  AlertSeverity,
  AlertState,
  ObservabilityWebhookType,
} from 'generated/graphql'
import { AlertDocument } from 'generated/graphql-documents'
import { GraphQLError } from 'graphql'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { ALERT_ABS_PATH } from 'routes/alertRoutesConsts'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { AlertDetails } from './AlertDetails'

const alert = {
  __typename: 'Alert',
  id: 'alert-1',
  title: 'High error rate',
  message: 'errors are up',
  type: ObservabilityWebhookType.Grafana,
  severity: AlertSeverity.High,
  state: AlertState.Firing,
  fingerprint: 'fp',
  url: null,
  annotations: null,
  tags: [],
  insight: null,
  resolution: null,
  workbench: { __typename: 'Workbench', id: 'wb-1', name: 'bench' },
  workbenchJob: null,
  updatedAt: null,
  cluster: { __typename: 'Cluster', id: 'clu-1', name: 'prod' },
  serviceDeployment: {
    __typename: 'ServiceDeployment',
    id: 'svc-1',
    name: 'api',
    cluster: { __typename: 'Cluster', id: 'clu-1' },
  },
  value: null,
  silenceUrl: null,
  flow: null,
  timeseries: null,
  // can't read the workbench, so the link falls back to the service
  readableParents: [AlertParent.Service, AlertParent.Cluster],
}

function renderPage(mock: MockedResponse) {
  render(
    <MockedProvider mocks={[mock]}>
      <MemoryRouter initialEntries={['/alerts/alert-1']}>
        <ThemeProvider theme={styledThemeDark}>
          <BreadcrumbsProvider>
            <Routes>
              <Route
                path={ALERT_ABS_PATH}
                element={<AlertDetails />}
              />
            </Routes>
          </BreadcrumbsProvider>
        </ThemeProvider>
      </MemoryRouter>
    </MockedProvider>
  )
}

describe('AlertDetails', () => {
  it('shows the alert and links to the most specific readable parent', async () => {
    renderPage({
      request: { query: AlertDocument, variables: { id: 'alert-1' } },
      result: { data: { alert } },
    })

    expect(
      await screen.findByRole('heading', { name: 'High error rate' })
    ).toBeTruthy()
    const link = screen.getByRole('link', { name: 'View in service api' })
    expect(link.getAttribute('href')).toBe(
      '/cd/clusters/clu-1/services/svc-1/observability/alerts'
    )
  })

  it('shows the title once when it is the heading', async () => {
    renderPage({
      request: { query: AlertDocument, variables: { id: 'alert-1' } },
      result: { data: { alert } },
    })

    await screen.findByRole('heading', { name: 'High error rate' })
    expect(screen.getAllByText('High error rate')).toHaveLength(1)
  })

  it('shows the summary once, plus the alert information', async () => {
    renderPage({
      request: { query: AlertDocument, variables: { id: 'alert-1' } },
      result: {
        data: {
          alert: {
            ...alert,
            annotations: { summary: 'Too many 500s', runbook: 'r1' },
            updatedAt: '2026-12-01T10:00:00Z',
          },
        },
      },
    })

    await screen.findByRole('heading', { name: 'Too many 500s' })
    expect(screen.getAllByText('Too many 500s')).toHaveLength(1)
    expect(screen.getByText('Alert information')).toBeTruthy()
    expect(screen.getByText('Fingerprint')).toBeTruthy()
    expect(screen.getByText('fp')).toBeTruthy()
    expect(screen.getByText('errors are up')).toBeTruthy()
    expect(screen.getByText('runbook')).toBeTruthy()
  })

  it('explains when the alert is missing or not readable', async () => {
    renderPage({
      request: { query: AlertDocument, variables: { id: 'alert-1' } },
      result: { errors: [new GraphQLError('forbidden')] },
    })

    expect(await screen.findByText('Alert not found')).toBeTruthy()
  })
})
