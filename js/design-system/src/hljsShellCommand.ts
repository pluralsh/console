import type { HLJSApi, Language, Mode } from 'highlight.js'

const WORD = /(?:[^\s;&|<>()'"`$\\]|\\.)+/

/**
 * A command line as a terminal shows it, the way editors' shell grammars read it: the word in command position
 * (`keyword`), its arguments (`string`) and flags (`attr`), with operators, redirects, variables and quoting.
 * highlight.js's bash grammar only colors a fixed list of builtins wherever they appear, so `go test` gets
 * `test` and not `go`. A leading `$ ` prompt is dimmed.
 */
export function shellCommand(hljs: HLJSApi): Language {
  const variable: Mode = {
    scope: 'variable',
    variants: [
      { begin: /\$\{/, end: /\}/ },
      { match: /\$(?:[A-Za-z_]\w*|[0-9@#?$!*-])/ },
    ],
  }
  const subst: Mode = { scope: 'subst', begin: /\$\(/, end: /\)/ }
  const strings: Mode[] = [
    {
      scope: 'string',
      begin: /"/,
      end: /"/,
      contains: [{ match: /\\./ }, variable, subst],
    },
    { scope: 'string', begin: /\$?'/, end: /'/ },
  ]
  const redirect: Mode = {
    scope: 'operator',
    match: /\d*(?:&>>?|>>?|<<<|<<-?|<)(?:&(?:\d+|-))?/,
  }
  const comment = hljs.COMMENT(/#/, /$/)
  const args: Mode = {
    end: /(?=\|\||&&|[|;&)\n])/,
    contains: [
      { match: /\\\n/ },
      comment,
      ...strings,
      variable,
      subst,
      redirect,
      { scope: 'attr', match: /--?[A-Za-z0-9][\w-]*/ },
      { scope: 'string', match: WORD },
    ],
  }
  const command: Mode[] = [
    { scope: 'comment', match: /^\$ / },
    comment,
    { scope: 'operator', match: /\|\||&&|\|&?|;;?|&/ },
    redirect,
    // FOO=bar before a command
    {
      scope: 'variable',
      match: /[A-Za-z_]\w*\+?=(?:"(?:[^"\\]|\\.)*"|'[^']*'|\S*)/,
    },
    // control words and prefixes are followed by another command
    {
      scope: 'keyword',
      match:
        /(?:if|then|else|elif|fi|while|until|do|done|esac|!|sudo|time|nohup|exec|command|builtin)(?=\s|$)/,
    },
    { scope: 'keyword', match: /(?:for|case|select)(?=\s)/, starts: args },
    ...strings,
    variable,
    subst,
    { scope: 'keyword', match: WORD, starts: args },
  ]
  subst.contains = command
  return {
    name: 'Shell command',
    disableAutodetect: true,
    contains: command,
  }
}
