import { describe, expect, it } from 'vitest'
import { devboxResources, devboxSizing } from './devboxSizing'

describe('devboxSizing', () => {
  it('joins the per-instance resources', () => {
    expect(devboxSizing({ cpu: '2', memory: '4Gi', disk: '20Gi' })).toBe(
      '2 CPU · 4Gi memory · 20Gi disk'
    )
  })

  it('skips missing resources', () => {
    expect(devboxSizing({ memory: '8Gi' })).toBe('8Gi memory')
  })

  it('is empty without resources', () => {
    expect(devboxSizing(null)).toBeNull()
    expect(devboxSizing({})).toBeNull()
  })
})

describe('devboxResources', () => {
  it('splits the set resources for their icons', () => {
    expect(devboxResources({ cpu: 4, disk: '50Gi' })).toEqual([
      { kind: 'cpu', value: '4', label: '4 CPU' },
      { kind: 'disk', value: '50Gi', label: '50Gi disk' },
    ])
  })
})
