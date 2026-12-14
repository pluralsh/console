import chroma from 'chroma-js'
import { describe, expect, it } from 'vitest'

import { styledThemeDark, styledThemeLight } from '../theme'
import { getDiffViewerColors } from './diffViewerColors'

// Accessibility checks for the diff colors, shared by DiffViewer and the console's
// AgentRunPatchView (devbox Changes tab, agent run diffs). Tints are translucent, so each one is
// composited over every fill a diff can sit on (fill -> line tint -> word tint),
// the way the browser paints them, before measuring.
//
// - Text: WCAG 2.2 AA 1.4.3, 4.5:1 for code text and the +/- markers, on both the
//   line tint and the word highlight.
// - Tints: WCAG has no rule for how distinct a highlight must be (the +/- markers
//   carry the meaning, 1.4.1), and contrast ratio barely moves for a dark red
//   tint, so we measure perceptual difference (CIEDE2000 deltaE) instead.
//   Around 10 is "noticeable"; the colors this replaced scored 9-11 and were hard
//   to read, so we hold 12.
const TEXT_MIN_CONTRAST = 4.5
const TINT_MIN_DELTA_E = 12

const FILLS = [
  'fill-zero',
  'fill-one',
  'fill-two',
  'fill-three',
  'fill-accent',
] as const

const over = (color: string, base: string) => {
  const c = chroma(color)
  return chroma.mix(base, c.alpha(1), c.alpha(), 'rgb').hex()
}

describe.each([
  ['dark', styledThemeDark],
  ['light', styledThemeLight],
] as const)('diff viewer colors (%s)', (_, theme) => {
  const diff = getDiffViewerColors(theme)

  describe.each(FILLS)('on %s', (fill) => {
    const base = theme.colors[fill]

    describe.each([
      ['removed', diff.removedLine, diff.removedWord, diff.removedMarker],
      ['added', diff.addedLine, diff.addedWord, diff.addedMarker],
    ] as const)('%s lines', (_kind, lineTint, wordTint, marker) => {
      const line = over(lineTint, base)
      const word = over(wordTint, line)

      it('keeps code text readable on the line and the changed words', () => {
        expect(chroma.contrast(diff.text, line)).toBeGreaterThanOrEqual(
          TEXT_MIN_CONTRAST
        )
        expect(chroma.contrast(diff.text, word)).toBeGreaterThanOrEqual(
          TEXT_MIN_CONTRAST
        )
      })

      it('keeps the +/- marker readable', () => {
        expect(chroma.contrast(marker, line)).toBeGreaterThanOrEqual(
          TEXT_MIN_CONTRAST
        )
      })

      it('sets the line apart from the fill', () => {
        expect(chroma.deltaE(line, base)).toBeGreaterThanOrEqual(
          TINT_MIN_DELTA_E
        )
      })

      it('sets the changed words apart from the line', () => {
        expect(chroma.deltaE(word, line)).toBeGreaterThanOrEqual(
          TINT_MIN_DELTA_E
        )
      })
    })
  })
})
