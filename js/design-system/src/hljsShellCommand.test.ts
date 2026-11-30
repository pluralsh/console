import { describe, expect, it } from 'vitest'

import hljs from './hljs'

const ENTITIES: Record<string, string> = {
  '&amp;': '&',
  '&lt;': '<',
  '&gt;': '>',
  '&quot;': '"',
  '&#x27;': "'",
}

// innermost spans as "scope:text"
function tokens(code: string) {
  const html = hljs.highlight(code, { language: 'shell-command' }).value
  return [...html.matchAll(/<span class="hljs-([\w-]+)">([^<]*)<\/span>/g)].map(
    ([, scope, text]) =>
      `${scope}:${text.replace(/&(?:amp|lt|gt|quot|#x27);/g, (e) => ENTITIES[e])}`
  )
}

describe('shell-command', () => {
  it('colors commands by position, not by name', () => {
    expect(
      tokens(
        '$ cd /code/console && gofmt -l pkg/daemon; go test ./pkg/acp/ -count=1 2>&1 | tail -6'
      )
    ).toEqual([
      'comment:$ ',
      'keyword:cd',
      'string:/code/console',
      'operator:&&',
      'keyword:gofmt',
      'attr:-l',
      'string:pkg/daemon',
      'operator:;',
      'keyword:go',
      'string:test',
      'string:./pkg/acp/',
      'attr:-count',
      'string:=1',
      'operator:2>&1',
      'operator:|',
      'keyword:tail',
      'attr:-6',
    ])
  })

  it('handles paths as commands, quoting, variables and substitutions', () => {
    expect(
      tokens(
        `FOO=1 ~/.threads/x/scripts/fetch metrics "run $HOME" 'a b' $(git rev-parse HEAD) > out.log`
      )
    ).toEqual([
      'variable:FOO=1',
      'keyword:~/.threads/x/scripts/fetch',
      'string:metrics',
      'variable:$HOME',
      "string:'a b'",
      'keyword:git',
      'string:rev-parse',
      'string:HEAD',
      'operator:>',
      'string:out.log',
    ])
  })

  it('treats the word after sudo and a line break as a command', () => {
    const t = tokens('sudo apt-get install -y jq \\\n  curl\nls -la')
    expect(t.slice(0, 3)).toEqual([
      'keyword:sudo',
      'keyword:apt-get',
      'string:install',
    ])
    expect(t).toContain('string:curl')
    expect(t.slice(-2)).toEqual(['keyword:ls', 'attr:-la'])
  })
})
