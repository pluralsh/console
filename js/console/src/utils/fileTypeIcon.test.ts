import { describe, expect, it } from 'vitest'

import { getFileTypeIconKey } from './file'

describe('getFileTypeIconKey', () => {
  it('keys files by extension', () => {
    expect(getFileTypeIconKey('main.go')).toBe('go')
    expect(getFileTypeIconKey('App.TSX')).toBe('tsx')
    expect(getFileTypeIconKey('devboxes.ex')).toBe('ex')
  })

  it('knows some files by name', () => {
    expect(getFileTypeIconKey('go.mod')).toBe('gomod')
    expect(getFileTypeIconKey('go.sum')).toBe('gomod')
    expect(getFileTypeIconKey('package.json')).toBe('npm')
    expect(getFileTypeIconKey('tsconfig.json')).toBe('tsconfig')
    expect(getFileTypeIconKey('Dockerfile')).toBe('dockerfile')
    expect(getFileTypeIconKey('gateway.Dockerfile')).toBe('dockerfile')
    expect(getFileTypeIconKey('.env.local')).toBe('env')
    expect(getFileTypeIconKey('LICENSE')).toBe('license')
  })
})
