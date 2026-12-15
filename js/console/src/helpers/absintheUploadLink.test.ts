import { execute, gql } from '@apollo/client/core'
import { describe, expect, it, vi } from 'vitest'

import { createLink, extractFiles } from './absintheUploadLink'

describe('extractFiles', () => {
  it('names each file in a list for its own part, and leaves the input alone', () => {
    const a = new File(['a'], 'a.png')
    const b = new File(['b'], 'b.txt')
    const variables = { id: 't1', attachments: [a, b], nested: { file: a } }

    const { variables: sent, files } = extractFiles(variables)

    expect(sent).toEqual({
      id: 't1',
      attachments: ['upload0', 'upload1'],
      nested: { file: 'upload2' },
    })
    expect(files.map((f) => [f.name, f.file])).toEqual([
      ['upload0', a],
      ['upload1', b],
      ['upload2', a],
    ])
    // a retry sends the files again, not the names
    expect(variables.attachments).toEqual([a, b])
  })

  it('finds nothing in variables without files', () => {
    expect(extractFiles({ id: 't1', list: [1, 'x', null] }).files).toEqual([])
  })
})

describe('createLink', () => {
  it('sends files as multipart parts named by their variables', async () => {
    const fetch = vi.fn(
      async (_uri: string, _options: { body: FormData }) =>
        new Response(JSON.stringify({ data: { promptDevboxThread: null } }), {
          headers: { 'content-type': 'application/json' },
        })
    )
    const file = new File(['hello'], 'notes.txt')
    const query = gql`
      mutation Prompt($id: ID!, $attachments: [Upload]) {
        promptDevboxThread(id: $id, attachments: $attachments) {
          id
        }
      }
    `
    await new Promise((resolve, reject) =>
      execute(createLink({ uri: '/gql', fetch }), {
        query,
        variables: { id: 't1', attachments: [file] },
      }).subscribe({ next: resolve, error: reject })
    )

    const { body } = fetch.mock.calls[0][1]
    expect(JSON.parse(body.get('variables') as string)).toEqual({
      id: 't1',
      attachments: ['upload0'],
    })
    expect((body.get('upload0') as File).name).toBe('notes.txt')
  })
})
