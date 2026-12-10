import { createColumnHelper } from '@tanstack/react-table'
import { renderHook } from '@testing-library/react'
import type { TypesObjectMeta, TypesTypeMeta } from 'generated/kubernetes'
import { describe, expect, it } from 'vitest'

import { useCodeTabs, useDefaultColumns } from './utils'

describe('Kubernetes table columns and code tabs', () => {
  it('keeps the action cell mounted across renders with the same helper', () => {
    const helper = createColumnHelper<{
      objectMeta: TypesObjectMeta
      typeMeta: TypesTypeMeta
    }>()
    const { result, rerender } = renderHook(() => useDefaultColumns(helper))
    const columns = result.current
    rerender()
    expect(result.current).toBe(columns)
    expect(result.current.colAction.cell).toBe(columns.colAction.cell)
  })

  it('reuses serialized tabs until the policy object changes', () => {
    const policy = { port: 80 }
    const { result, rerender } = renderHook((obj) => useCodeTabs(obj), {
      initialProps: policy,
    })
    const tabs = result.current
    rerender(policy)
    expect(result.current).toBe(tabs)
    rerender({ port: 443 })
    expect(result.current.map(({ content }) => content)).toEqual([
      'port: 443\n',
      JSON.stringify({ port: 443 }, null, 2),
    ])
  })
})
