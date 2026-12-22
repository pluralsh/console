import { styledThemeDark } from '@pluralsh/design-system'
import { fireEvent, render, screen, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { ThemeProvider } from 'styled-components'
import { describe, expect, it, vi } from 'vitest'

import { ChatMarkdown } from './ChatMarkdown'
import {
  DevboxFileOpenContext,
  DevboxImageLink,
  devboxLinkPath,
  devboxLocalUrl,
  withSlashCommandChip,
} from './DevboxFileChip'

const renderMarkdown = (
  text: string,
  openFile?: (path: string) => void,
  cwd = '/home/devbox/console'
) =>
  render(
    <MemoryRouter>
      <ThemeProvider theme={styledThemeDark}>
        <DevboxFileOpenContext value={openFile ? { openFile, cwd } : null}>
          <ChatMarkdown text={text} />
        </DevboxFileOpenContext>
      </ThemeProvider>
    </MemoryRouter>
  )

describe('withSlashCommandChip', () => {
  it('chips only a leading command and renders it', () => {
    expect(withSlashCommandChip('/review the tests')).toBe(
      '<plrl-devbox-command command="review"></plrl-devbox-command> the tests'
    )
    expect(withSlashCommandChip('run /review')).toBe('run /review')

    renderMarkdown(withSlashCommandChip('/skill:refactor now'))
    expect(screen.getByText('/skill:refactor')).toBeTruthy()
  })
})

describe('DevboxPlanChip', () => {
  const tag =
    '<plrl-devbox-plan path="/home/devbox/.claude/plans/x.md" title="Token federation"></plrl-devbox-plan>'

  it('opens in the plans panel, labelled with its title', () => {
    const openFile = vi.fn()
    const openPlan = vi.fn()
    render(
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <DevboxFileOpenContext value={{ openFile, openPlan, cwd: '/' }}>
            <ChatMarkdown text={`see ${tag}`} />
          </DevboxFileOpenContext>
        </ThemeProvider>
      </MemoryRouter>
    )
    fireEvent.click(screen.getByText('Token federation'))
    expect(openPlan).toHaveBeenCalledWith('/home/devbox/.claude/plans/x.md')
    expect(openFile).not.toHaveBeenCalled()
  })

  it('falls back to the files panel, and to the file name without a title', () => {
    const openFile = vi.fn()
    renderMarkdown(
      '<plrl-devbox-plan path="/home/devbox/.claude/plans/x.md"></plrl-devbox-plan>',
      openFile
    )
    fireEvent.click(screen.getByText('x.md'))
    expect(openFile).toHaveBeenCalledWith('/home/devbox/.claude/plans/x.md')
  })

  it('is plain text outside a devbox transcript', () => {
    renderMarkdown(tag)
    expect(screen.getByText('Token federation').closest('button')).toBeNull()
  })
})

describe('DevboxFileChip', () => {
  it('renders file tags as chips that open the path', () => {
    const openFile = vi.fn()
    renderMarkdown(
      'explain <plrl-devbox-file path="/home/devbox/console/"></plrl-devbox-file> and <plrl-devbox-file path="/home/devbox/main.go"></plrl-devbox-file>',
      openFile
    )
    fireEvent.click(screen.getByText('console/'))
    expect(openFile).toHaveBeenCalledWith('/home/devbox/console/')
    fireEvent.click(screen.getByText('main.go'))
    expect(openFile).toHaveBeenLastCalledWith('/home/devbox/main.go')
  })

  it('chips a playwright screenshot link, opening it in the files panel', () => {
    const openFile = vi.fn()
    // what playwright-mcp reports after a screenshot
    renderMarkdown(
      '- [Screenshot of element](/home/devbox/.playwright-mcp/element-2026.png)\n- [docs](README.md)',
      openFile
    )
    fireEvent.click(screen.getByRole('button', { name: /element-2026\.png/ }))
    expect(openFile).toHaveBeenCalledWith(
      '/home/devbox/.playwright-mcp/element-2026.png'
    )
    expect(screen.getByText('Screenshot of element')).toBeTruthy()
    // other links stay links
    expect(screen.getByText('docs').closest('a')).toBeTruthy()
  })

  it('names an attachment by its file, with its file type icon', () => {
    render(
      <ThemeProvider theme={styledThemeDark}>
        <DevboxFileOpenContext value={{ openFile: vi.fn() }}>
          <DevboxImageLink path="/home/devbox/.uploads/sidebar.png" />
        </DevboxFileOpenContext>
      </ThemeProvider>
    )
    expect(screen.getByText('sidebar.png')).toBeTruthy()
    expect(screen.getByRole('img').getAttribute('src')).toContain(
      'file_type_image'
    )
  })

  it('renders a plain chip outside a devbox', () => {
    renderMarkdown(
      'see <plrl-devbox-file path="/home/devbox/main.go"></plrl-devbox-file>'
    )
    expect(screen.getByText('main.go')).toBeTruthy()
    expect(screen.queryByRole('button')).toBeNull()
  })
})

describe('DevboxElementChip', () => {
  const tag =
    '<plrl-devbox-element url="http://localhost:3000/settings" selector="button[data-testid=&quot;save&quot;]" tag="button" text="Save changes" html="&lt;button&gt;Save changes&lt;/button&gt;"></plrl-devbox-element>'

  it('renders picked elements as chips that open their page', () => {
    const openUrl = vi.fn()
    render(
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <DevboxFileOpenContext value={{ openFile: vi.fn(), openUrl }}>
            <ChatMarkdown text={`make ${tag} blue`} />
          </DevboxFileOpenContext>
        </ThemeProvider>
      </MemoryRouter>
    )
    fireEvent.click(screen.getByText('<button> Save changes'))
    expect(openUrl).toHaveBeenCalledWith('http://localhost:3000/settings')
  })

  it('renders a plain chip without a browser', () => {
    renderMarkdown(`make ${tag} blue`)
    expect(screen.getByText('<button> Save changes')).toBeTruthy()
    expect(screen.queryByRole('button')).toBeNull()
  })
})

describe('devboxLinkPath', () => {
  const cwd = '/home/devbox/console'

  it('resolves relative links against the working directory', () => {
    expect(devboxLinkPath('src/main.go', cwd)).toBe(
      '/home/devbox/console/src/main.go'
    )
    expect(devboxLinkPath('./src/../go.mod', `${cwd}/`)).toBe(
      '/home/devbox/console/go.mod'
    )
    expect(devboxLinkPath('../other/', cwd)).toBe('/home/devbox/other/')
    expect(devboxLinkPath('src/main.go', null)).toBeNull()
  })

  it('keeps absolute and file:// paths, dropping line suffixes', () => {
    expect(devboxLinkPath('/etc/hosts', null)).toBe('/etc/hosts')
    expect(devboxLinkPath('file:///home/devbox/a%20b.go', null)).toBe(
      '/home/devbox/a b.go'
    )
    expect(devboxLinkPath('src/main.go#L12', cwd)).toBe(
      '/home/devbox/console/src/main.go'
    )
    expect(devboxLinkPath('src/main.go:12:3', cwd)).toBe(
      '/home/devbox/console/src/main.go'
    )
  })

  it('leaves external links and anchors alone', () => {
    for (const href of [
      'https://plural.sh/docs',
      'mailto:hi@plural.sh',
      '//cdn.example.com/x.js',
      '#usage',
      '',
    ])
      expect(devboxLinkPath(href, cwd)).toBeNull()
  })
})

describe('DevboxMarkdownLink', () => {
  it('opens workspace links in the files panel', () => {
    const openFile = vi.fn()
    renderMarkdown(
      'see [main.go](src/main.go:4) and [docs](https://plural.sh)',
      openFile
    )
    fireEvent.click(screen.getByText('main.go'))
    expect(openFile).toHaveBeenCalledWith('/home/devbox/console/src/main.go')

    const external = screen.getByText('docs')
    expect(external.getAttribute('target')).toBe('_blank')
    fireEvent.click(external)
    expect(openFile).toHaveBeenCalledTimes(1)
  })

  it('renders relative links as plain links outside a devbox', () => {
    renderMarkdown('see [main.go](src/main.go)')
    expect(screen.getByText('main.go').getAttribute('target')).toBe('_blank')
  })

  it("opens the box's own servers in its browser", () => {
    const openFile = vi.fn()
    const openUrl = vi.fn()
    render(
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <DevboxFileOpenContext value={{ openFile, openUrl }}>
            <ChatMarkdown text="running at http://localhost:3000/login and [docs](https://plural.sh)" />
          </DevboxFileOpenContext>
        </ThemeProvider>
      </MemoryRouter>
    )
    fireEvent.click(screen.getByText('http://localhost:3000/login'))
    expect(openUrl).toHaveBeenCalledWith('http://localhost:3000/login')
    fireEvent.click(screen.getByText('docs'))
    expect(openUrl).toHaveBeenCalledTimes(1)
    expect(openFile).not.toHaveBeenCalled()
  })

  it('keeps localhost links plain when the box has no browser', () => {
    renderMarkdown('[app](http://localhost:3000)', vi.fn())
    expect(screen.getByText('app').getAttribute('target')).toBe('_blank')
  })
})

describe('devboxLocalUrl', () => {
  it('recognizes loopback servers', () => {
    expect(devboxLocalUrl('http://localhost:3000/a?b=1')).toBe(
      'http://localhost:3000/a?b=1'
    )
    expect(devboxLocalUrl('https://app.localhost:8443')).toBe(
      'https://app.localhost:8443/'
    )
    expect(devboxLocalUrl('http://127.0.0.1:8080')).toBe(
      'http://127.0.0.1:8080/'
    )
    expect(devboxLocalUrl('http://[::1]:5173/')).toBe('http://[::1]:5173/')
    expect(devboxLocalUrl('http://0.0.0.0:4000/x')).toBe(
      'http://localhost:4000/x'
    )
  })

  it('leaves other links alone', () => {
    for (const href of [
      'https://plural.sh',
      'http://localhost.example.com',
      'ftp://localhost/x',
      'src/main.go',
      '',
    ])
      expect(devboxLocalUrl(href)).toBeNull()
  })
})

describe('DevboxMarkdownImage', () => {
  const renderImage = (
    text: string,
    readFile?: (path: string) => Promise<{ dataUrl?: string }>
  ) => {
    const openFile = vi.fn()
    render(
      <MemoryRouter>
        <ThemeProvider theme={styledThemeDark}>
          <DevboxFileOpenContext
            value={{ openFile, readFile, cwd: '/home/dev' }}
          >
            <ChatMarkdown text={text} />
          </DevboxFileOpenContext>
        </ThemeProvider>
      </MemoryRouter>
    )
    return openFile
  }

  it('shows an image on the box inline, opening it in the files panel', async () => {
    const readFile = vi.fn(async () => ({
      dataUrl: 'data:image/png;base64,AAAA',
    }))
    const openFile = renderImage('![the sidebar](/home/dev/shot.png)', readFile)

    const img = await screen.findByAltText('the sidebar')
    expect(img.getAttribute('src')).toBe('data:image/png;base64,AAAA')
    expect(readFile).toHaveBeenCalledWith('/home/dev/shot.png')

    fireEvent.click(img)
    expect(openFile).toHaveBeenCalledWith('/home/dev/shot.png')
  })

  it("falls back to the image's chip when it can't be read", async () => {
    renderImage('![the sidebar](/home/dev/missing.png)', async () => {
      throw new Error('gone')
    })

    await waitFor(() =>
      expect(screen.getByRole('button', { name: /missing\.png/ })).toBeTruthy()
    )
  })

  it('leaves images off the box as plain images', () => {
    renderImage('![logo](https://example.com/logo.png)', vi.fn())
    expect(screen.getByAltText('logo').getAttribute('src')).toBe(
      'https://example.com/logo.png'
    )
  })
})

describe('inline code paths', () => {
  it('opens a path written as inline code in the files panel', () => {
    const openFile = vi.fn()
    renderMarkdown(
      'saved to `/home/dev/.threads/abc/sidebar-preview.png`, then ran `yarn lint` in `js/console` and `/`',
      openFile
    )

    fireEvent.click(
      screen.getByText('/home/dev/.threads/abc/sidebar-preview.png')
    )
    expect(openFile).toHaveBeenCalledWith(
      '/home/dev/.threads/abc/sidebar-preview.png'
    )
    // only absolute paths: commands, relative paths and the root stay code
    for (const code of ['yarn lint', 'js/console', '/'])
      expect(screen.getByText(code).closest('button')).toBeNull()
  })

  it('keeps paths as plain code outside a devbox', () => {
    renderMarkdown('see `/home/dev/notes.md`')
    expect(screen.getByText('/home/dev/notes.md').closest('button')).toBeNull()
  })
})
