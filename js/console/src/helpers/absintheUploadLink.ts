import {
  ApolloLink,
  HttpLink,
  Observable,
  type Operation,
} from '@apollo/client/core'
import { parseAndCheckHttpResponse } from '@apollo/client/link/http'
import { print } from 'graphql/language/printer'

// Absinthe's upload convention: a file travels as its own multipart part, and
// the variable that held it carries that part's name instead.
//
// This replaces apollo-absinthe-upload-link, which mangles the name of any file
// inside a list (`attachments: [file]` came through as `a.t.t.a.c.h.m.e.n.t.s.0`)
// and swaps the caller's own variables for those names, so a retry would send
// the names rather than the files.

export type ExtractedFile = { name: string; file: Blob }

const isFile = (value: unknown): value is Blob =>
  (typeof File !== 'undefined' && value instanceof File) ||
  (typeof Blob !== 'undefined' && value instanceof Blob)

const isFileList = (value: unknown): value is FileList =>
  typeof FileList !== 'undefined' && value instanceof FileList

const isPlainObject = (value: unknown): value is Record<string, unknown> =>
  !!value &&
  typeof value === 'object' &&
  (Object.getPrototypeOf(value) === Object.prototype ||
    Object.getPrototypeOf(value) === null)

/** Copies `variables` with each file swapped for the name of the part it travels in; the input is left as it was. */
export function extractFiles(variables: Record<string, unknown>): {
  variables: Record<string, unknown>
  files: ExtractedFile[]
} {
  const files: ExtractedFile[] = []
  const walk = (value: unknown): unknown => {
    if (isFile(value)) {
      const name = `upload${files.length}`
      files.push({ name, file: value })
      return name
    }
    if (isFileList(value)) return Array.from(value).map(walk)
    if (Array.isArray(value)) return value.map(walk)
    if (isPlainObject(value))
      return Object.fromEntries(
        Object.entries(value).map(([k, v]) => [k, walk(v)])
      )
    return value
  }
  return {
    variables: walk(variables) as Record<string, unknown>,
    files,
  }
}

type UploadLinkOptions = {
  uri: string
  // the console's own fetch (xhr for upload progress) is looser than the dom's
  fetch?: (uri: any, options: any) => Promise<any>
  headers?: Record<string, string>
  credentials?: RequestCredentials
}

function createUploadMiddleware({
  uri,
  fetch: customFetch,
  headers,
  credentials,
}: UploadLinkOptions) {
  return new ApolloLink((operation: Operation, forward) => {
    if (typeof FormData === 'undefined' || !operation.variables)
      return forward(operation)
    const { variables, files } = extractFiles(operation.variables)
    if (!files.length) return forward(operation)

    const formData = new FormData()
    formData.append('query', print(operation.query))
    formData.append('variables', JSON.stringify(variables))
    for (const { name, file } of files) formData.append(name, file)

    const context = operation.getContext()
    const options = {
      ...(context.fetchOptions ?? {}),
      method: 'POST',
      headers: { ...context.headers, ...headers },
      body: formData,
      credentials,
    }
    const send = customFetch ?? ((u: string, o: RequestInit) => fetch(u, o))

    return new Observable((observer) => {
      send(uri, options)
        .then((response: Response) => {
          operation.setContext({ response })
          return response
        })
        .then(parseAndCheckHttpResponse(operation))
        .then((result) => {
          observer.next(result)
          observer.complete()
        })
        .catch((err) => {
          if (err?.result?.errors && err.result.data) observer.next(err.result)
          observer.error(err)
        })
    })
  })
}

export const createLink = (opts: UploadLinkOptions) =>
  ApolloLink.concat(
    createUploadMiddleware(opts),
    new HttpLink({ ...opts, fetch: opts.fetch as typeof fetch | undefined })
  )
