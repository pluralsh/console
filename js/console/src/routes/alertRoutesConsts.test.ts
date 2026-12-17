import { AlertParent } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import { getAlertParentPath } from './alertRoutesConsts'

const ALL_PARENTS = Object.values(AlertParent)

describe('getAlertParentPath', () => {
  const parents = {
    id: 'a',
    workbench: { id: 'wb' },
    serviceDeployment: { id: 'svc', cluster: { id: 'clu' } },
    flow: { id: 'fl' },
    cluster: { id: 'clu' },
  }

  it('prefers the workbench', () => {
    expect(
      getAlertParentPath({ ...parents, readableParents: ALL_PARENTS })
    ).toBe('/workbenches/wb/alerts?alert=a')
  })

  it('falls back to the service, then flow, then cluster', () => {
    const { workbench: _w, ...noWorkbench } = parents
    const { serviceDeployment: _s, ...noService } = noWorkbench
    const { flow: _f, ...noFlow } = noService

    expect(
      getAlertParentPath({ ...noWorkbench, readableParents: ALL_PARENTS })
    ).toBe('/cd/clusters/clu/services/svc/observability/alerts?alert=a')
    expect(
      getAlertParentPath({ ...noService, readableParents: ALL_PARENTS })
    ).toBe('/flows/fl/alerts?alert=a')
    expect(
      getAlertParentPath({ ...noFlow, readableParents: ALL_PARENTS })
    ).toBe('/cd/clusters/clu/alerts?alert=a')
  })

  it('skips parents the user cannot read', () => {
    expect(
      getAlertParentPath({
        ...parents,
        readableParents: [AlertParent.Service, AlertParent.Cluster],
      })
    ).toBe('/cd/clusters/clu/services/svc/observability/alerts?alert=a')
    expect(
      getAlertParentPath({ ...parents, readableParents: [AlertParent.Cluster] })
    ).toBe('/cd/clusters/clu/alerts?alert=a')
  })

  it('returns null without a readable parent that has an alerts view', () => {
    expect(
      getAlertParentPath({ id: 'a', readableParents: ALL_PARENTS })
    ).toBeNull()
    expect(
      getAlertParentPath({
        id: 'a',
        serviceDeployment: { id: 'svc' },
        readableParents: ALL_PARENTS,
      })
    ).toBeNull()
    expect(
      getAlertParentPath({ ...parents, readableParents: [AlertParent.Project] })
    ).toBeNull()
    expect(getAlertParentPath(parents)).toBeNull()
  })
})
