import chroma from 'chroma-js'
import { type DefaultTheme } from 'styled-components'

const tint = (color: string, alpha: number) => chroma(color).alpha(alpha).css()

// Alphas for the diff tints, per mode. Tints use the vivid red/green
// (not the dark 800/850 shades) so removed lines stay red rather than turning
// muddy brown on our grey fills. A hue's alpha depends on how far it sits from
// the fill: on dark fills red needs more than green, on light fills green does.
// diffViewerColors.test.ts checks these against every fill a diff can sit on:
// change one and run the test.
const ALPHAS = {
  dark: {
    removedLine: 0.18,
    removedWord: 0.4,
    addedLine: 0.12,
    addedWord: 0.28,
  },
  light: {
    removedLine: 0.13,
    removedWord: 0.24,
    addedLine: 0.18,
    addedWord: 0.4,
  },
} as const

export function getDiffViewerColors(theme: DefaultTheme) {
  const { colors, mode } = theme
  const dark = mode === 'dark'
  const a = ALPHAS[dark ? 'dark' : 'light']
  const removed = colors.red[500]
  const added = dark ? colors.green[500] : colors.green[600]

  return {
    removedLine: tint(removed, a.removedLine),
    removedWord: tint(removed, a.removedWord),
    addedLine: tint(added, a.addedLine),
    addedWord: tint(added, a.addedWord),
    text: colors.text,
    removedMarker: dark ? colors.red[200] : colors.red[700],
    addedMarker: dark ? colors.green[300] : colors.green[800],
  }
}

export type DiffViewerColors = ReturnType<typeof getDiffViewerColors>
