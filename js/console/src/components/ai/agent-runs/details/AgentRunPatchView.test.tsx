import {
  getDiffViewerColors,
  styledThemeDark,
  styledThemeLight,
} from '@pluralsh/design-system'
import { render } from '@testing-library/react'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it } from 'vitest'

import { AgentRunPatchView } from './AgentRunPatchView'

const PATCH = `diff --git a/nav.tsx b/nav.tsx
--- a/nav.tsx
+++ b/nav.tsx
@@ -1,3 +1,3 @@
 <div
-  className="basis-90 px-2"
+  className="px-2"
 />
`

// the devbox Changes tab and agent run diffs must use the same, contrast-tested
// colors as the design system DiffViewer (see diffViewerColors.test.ts)
describe.each([
  ['dark', styledThemeDark],
  ['light', styledThemeLight],
] as const)('AgentRunPatchView colors (%s)', (_, theme) => {
  it('uses the shared diff colors', () => {
    const { container } = render(
      <ThemeProvider theme={theme}>
        <AgentRunPatchView patch={PATCH} />
      </ThemeProvider>
    )
    const diff = getDiffViewerColors(theme)
    const css = [...document.querySelectorAll('style')]
      .map((s) => s.textContent)
      .join('\n')
    const root = container.firstElementChild as HTMLElement
    const rule = [...root.classList]
      .map((cls) => css.match(new RegExp(`\\.${cls}\\{([^}]*)\\}`))?.[1])
      .find(Boolean)

    expect(rule).toContain(
      `--diff-code-delete-background-color:${diff.removedLine}`
    )
    expect(rule).toContain(
      `--diff-code-insert-background-color:${diff.addedLine}`
    )
    expect(rule).toContain(
      `--diff-code-delete-edit-background-color:${diff.removedWord}`
    )
    expect(rule).toContain(
      `--diff-code-insert-edit-background-color:${diff.addedWord}`
    )
    expect(rule).toContain(`--diff-code-insert-text-color:${diff.text}`)
  })
})
