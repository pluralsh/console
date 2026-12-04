#!/usr/bin/env node
// Flags inline styles that bypass the design system in console/src:
//   - numeric font sizes / line heights / weights / letter spacing
//     (use theme.partials.text.* or the typography components in
//     components/utils/typography/Text)
//   - hex / rgb() colour literals (use theme.colors['<semantic token>'])
//   - raw palette access like theme.colors.grey[800] (use semantic tokens such
//     as 'border', 'text-xlight', 'graph-blue')
//
// Existing violations are recorded in design-token-baseline.json. The check
// fails only when a file gains violations of a rule (a ratchet), so new code
// stays clean without a big-bang cleanup.
//
//   node scripts/check-design-tokens.mjs            check
//   node scripts/check-design-tokens.mjs --update   rewrite the baseline
//
// Silence a deliberate exception with a `design-token-ignore` comment on the
// same line or the line above.

import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'

const JS_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const SCAN_DIRS = ['console/src']
const SKIP_DIRS = new Set(['generated', 'node_modules', '__generated__'])
const BASELINE = join(JS_ROOT, 'scripts', 'design-token-baseline.json')

const RULES = {
  'raw-typography': {
    // a bare 0 (reset) is fine; any other literal number is not
    re: /\b(fontSize|lineHeight|fontWeight|letterSpacing)\s*:\s*['"`]?-?(0?\.\d|[1-9])/,
    hint: 'use theme.partials.text.* or a typography component (CaptionP, Body2P, …)',
  },
  'raw-color': {
    re: /['"`](#[0-9a-fA-F]{3,8}\b|rgba?\(|hsla?\()/,
    hint: "use a semantic token: theme.colors['…']",
  },
  'palette-color': {
    re: /\bcolors\.(grey|blue|green|red|purple|yellow|orange|teal|pink)\s*\[/,
    hint: "use a semantic token (e.g. 'border', 'text-xlight', 'graph-blue') instead of a palette shade",
  },
}

function* walk(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.isDirectory()) {
      if (!SKIP_DIRS.has(entry.name)) yield* walk(join(dir, entry.name))
    } else if (
      /\.(tsx?|jsx?)$/.test(entry.name) &&
      !/\.d\.ts$/.test(entry.name)
    ) {
      yield join(dir, entry.name)
    }
  }
}

function scan() {
  const found = {} // file -> rule -> [{ line, text }]
  for (const scanDir of SCAN_DIRS) {
    for (const abs of walk(join(JS_ROOT, scanDir))) {
      const file = relative(JS_ROOT, abs)
      const lines = readFileSync(abs, 'utf8').split('\n')
      lines.forEach((text, i) => {
        if (/design-token-ignore/.test(text)) return
        if (i > 0 && /design-token-ignore/.test(lines[i - 1])) return
        for (const [rule, { re }] of Object.entries(RULES)) {
          if (!re.test(text)) continue
          found[file] ??= {}
          found[file][rule] ??= []
          found[file][rule].push({ line: i + 1, text: text.trim() })
        }
      })
    }
  }
  return found
}

function counts(found) {
  const out = {}
  for (const file of Object.keys(found).sort()) {
    out[file] = {}
    for (const rule of Object.keys(found[file]).sort())
      out[file][rule] = found[file][rule].length
  }
  return out
}

const found = scan()

if (process.argv.includes('--update')) {
  writeFileSync(BASELINE, `${JSON.stringify(counts(found), null, 2)}\n`)
  const total = Object.values(found)
    .flatMap((r) => Object.values(r))
    .reduce((s, v) => s + v.length, 0)
  console.log(`design-token baseline updated: ${total} known violations`)
  process.exit(0)
}

const baseline = JSON.parse(readFileSync(BASELINE, 'utf8'))
const github = !!process.env.GITHUB_ACTIONS
let failures = 0
let improved = 0

for (const [file, rules] of Object.entries(found)) {
  for (const [rule, hits] of Object.entries(rules)) {
    const allowed = baseline[file]?.[rule] ?? 0
    if (hits.length <= allowed) continue
    failures++
    const { hint } = RULES[rule]
    console.error(
      `\n${file}: ${hits.length} ${rule} (baseline ${allowed}) — ${hint}`
    )
    for (const h of hits) {
      console.error(`  ${file}:${h.line}  ${h.text}`)
      if (github)
        console.log(
          `::error file=js/${file},line=${h.line},title=design-token ${rule}::${hint}`
        )
    }
  }
}
for (const [file, rules] of Object.entries(baseline))
  for (const [rule, n] of Object.entries(rules))
    if (n > (found[file]?.[rule]?.length ?? 0)) improved++

if (failures) {
  console.error(
    `\nDesign-token check failed: ${failures} file/rule pair(s) gained violations.` +
      '\nUse design-system tokens, or add a `design-token-ignore` comment for a deliberate exception.'
  )
  process.exit(1)
}
console.log(
  improved
    ? `design-token check passed (${improved} baseline entr${improved === 1 ? 'y' : 'ies'} improved — run \`yarn lint:tokens --update\` to lock it in)`
    : 'design-token check passed'
)
