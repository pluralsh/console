import { WorkbenchDevboxesQuery } from 'generated/graphql'
import { describe, expect, it } from 'vitest'

import { launchListsLayout } from './WorkbenchLaunch'

const withDevboxes = (devboxes: { id: string }[]) =>
  ({ workbench: { id: 'wb', devboxes } }) as WorkbenchDevboxesQuery

describe('launchListsLayout', () => {
  it('splits jobs and devboxes only with a runner attached', () => {
    expect(launchListsLayout(withDevboxes([{ id: 'box' }]), undefined)).toBe(
      'split'
    )
    expect(launchListsLayout(withDevboxes([]), undefined)).toBe('jobs')
  })

  it('waits for the answer, and takes an error as no runner', () => {
    expect(launchListsLayout(undefined, undefined)).toBe('loading')
    expect(launchListsLayout(undefined, new Error('nope'))).toBe('jobs')
  })
})
