import { DevboxFragment } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import { devboxProblems } from './devboxConditions'

const titles = (type: string, status: string, reason?: string) =>
  devboxProblems({
    conditions: [{ type, status, reason }],
  } as Pick<DevboxFragment, 'conditions'>).map((p) => p.title)

describe('devboxProblems', () => {
  it('names an outdated image only when it is outdated', () => {
    expect(titles('ImageOutdated', 'True', 'Outdated')).toEqual([
      'Base image is outdated',
    ])
    expect(titles('ImageOutdated', 'False', 'Current')).toEqual([])
  })

  it('takes other conditions as problems when they do not hold', () => {
    expect(titles('ImageResolved', 'True', 'Ready')).toEqual([])
    expect(titles('ImageResolved', 'False', 'NotFound')).toEqual([
      'ImageResolved: NotFound',
    ])
  })
})
