import { DevboxFragment } from 'generated/graphql'
import { isNonNullable } from 'utils/isNonNullable'

export const IMAGE_OUTDATED = 'ImageOutdated'

// conditions that name a problem, so they're healthy when false
const PROBLEM_WHEN_TRUE = new Set([IMAGE_OUTDATED, 'Draining'])

// what's wrong with a box, titled in plain words
export const devboxProblems = (box: Pick<DevboxFragment, 'conditions'>) =>
  (box.conditions ?? [])
    .filter(isNonNullable)
    .filter((c) =>
      PROBLEM_WHEN_TRUE.has(c.type) ? c.status === 'True' : c.status !== 'True'
    )
    .map((c) => ({
      type: c.type,
      title:
        c.type === IMAGE_OUTDATED
          ? 'Base image is outdated'
          : c.reason
            ? `${c.type}: ${c.reason}`
            : c.type,
      message: c.message,
    }))
