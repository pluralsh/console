import { AlertParent } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import { getAlertParentLink } from './alertRoutesConsts'

const ALL_PARENTS = Object.values(AlertParent)

describe('getAlertParentLink', () => {
  const parents = {
    workbench: { id: 'wb', name: 'bench' },
    serviceDeployment: { id: 'svc', name: 'api', cluster: { id: 'clu' } },
    flow: { id: 'fl', name: 'flow' },
    cluster: { id: 'clu', name: 'prod' },
  }

  it('prefers the workbench', () => {
    expect(
      getAlertParentLink({ ...parents, readableParents: ALL_PARENTS })
    ).toEqual({
      kind: AlertParent.Workbench,
      name: 'bench',
      path: '/workbenches/wb/alerts',
    })
  })

  it('falls back to the service, then flow, then cluster', () => {
    const { workbench: _w, ...noWorkbench } = parents
    const { serviceDeployment: _s, ...noService } = noWorkbench
    const { flow: _f, ...noFlow } = noService

    expect(
      getAlertParentLink({ ...noWorkbench, readableParents: ALL_PARENTS })?.path
    ).toBe('/cd/clusters/clu/services/svc/observability/alerts')
    expect(
      getAlertParentLink({ ...noService, readableParents: ALL_PARENTS })?.path
    ).toBe('/flows/fl/alerts')
    expect(
      getAlertParentLink({ ...noFlow, readableParents: ALL_PARENTS })
    ).toEqual({
      kind: AlertParent.Cluster,
      name: 'prod',
      path: '/cd/clusters/clu/alerts',
    })
  })

  it('skips parents the user cannot read', () => {
    expect(
      getAlertParentLink({
        ...parents,
        readableParents: [AlertParent.Service, AlertParent.Cluster],
      })?.kind
    ).toBe(AlertParent.Service)
    expect(
      getAlertParentLink({ ...parents, readableParents: [AlertParent.Cluster] })
        ?.kind
    ).toBe(AlertParent.Cluster)
  })

  it('returns null without a readable parent that has an alerts view', () => {
    expect(getAlertParentLink({ readableParents: ALL_PARENTS })).toBeNull()
    expect(
      getAlertParentLink({
        serviceDeployment: { id: 'svc' },
        readableParents: ALL_PARENTS,
      })
    ).toBeNull()
    expect(
      getAlertParentLink({ ...parents, readableParents: [AlertParent.Project] })
    ).toBeNull()
    expect(getAlertParentLink(parents)).toBeNull()
  })
})
