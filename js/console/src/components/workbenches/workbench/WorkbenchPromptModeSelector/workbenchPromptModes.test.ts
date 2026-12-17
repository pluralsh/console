import type { WorkbenchJobModes } from 'generated/graphql'
import { describe, expect, it } from 'vitest'
import {
  attributesForPromptMode,
  disableKubernetesModes,
  defaultFilesystemModes,
  effectiveFilesystemModes,
  enableKubernetesModes,
  fileActionsCustomized,
  fileActionsPillLabel,
  fileActionsSummary,
  fileDeletesAllowed,
  fileUpdatesAllowed,
  modesAttributes,
  modesFormValue,
  updateBudgetModes,
  updateCodingModes,
  updateFilesystemModes,
} from './workbenchPromptModes'

describe('workbench prompt modes', () => {
  it('maps the persisted review setting into form state', () => {
    const value = modesFormValue({
      coding: { approval: false, babysit: false, review: true },
    } as WorkbenchJobModes)

    expect(value?.coding?.review).toBe(true)
  })

  it('updates review mode while preserving other coding settings', () => {
    const value = updateCodingModes(
      { plan: false, coding: { approval: true, babysit: false } },
      { review: true }
    )

    expect(value).toMatchObject({
      plan: false,
      coding: { approval: true, babysit: false, review: true },
    })
  })

  it('clears coding review settings when read mode is selected', () => {
    const value = attributesForPromptMode('plan', {
      plan: false,
      coding: { review: true },
    })

    expect(value.plan).toBe(true)
    expect(value.coding).toBeUndefined()
  })

  it('maps the persisted node drain setting into form state', () => {
    const value = modesFormValue({
      kubernetes: { drain: true },
    } as WorkbenchJobModes)

    expect(value?.kubernetes?.drain).toBe(true)
  })

  it('clears node drain with other kubernetes actions', () => {
    const disabled = disableKubernetesModes({
      update: false,
      delete: false,
      exec: false,
      drain: true,
    })

    expect(disabled?.drain).toBe(false)
    expect(
      enableKubernetesModes({
        update: false,
        delete: false,
        exec: false,
        drain: true,
      }).drain
    ).toBe(true)
  })

  it('defaults file actions to updates on and deletes off', () => {
    for (const filesystem of [null, undefined, {}]) {
      expect(fileUpdatesAllowed(filesystem)).toBe(true)
      expect(fileDeletesAllowed(filesystem)).toBe(false)
      expect(fileActionsCustomized(filesystem)).toBe(false)
    }
    expect(fileActionsSummary(null)).toBe('Allow updates')
    expect(fileActionsSummary({ update: false })).toBe('Read only')
    expect(fileActionsSummary({ delete: true })).toBe(
      'Allow updates, Allow deletes'
    )
    expect(fileActionsCustomized({ update: false })).toBe(true)
    expect(fileActionsCustomized({ delete: true })).toBe(true)
    expect(fileActionsCustomized({ update: true, delete: false })).toBe(false)
  })

  it('sets file actions explicitly when one is changed', () => {
    expect(updateFilesystemModes(null, { delete: true }).filesystem).toEqual({
      update: true,
      delete: true,
    })
    expect(
      updateFilesystemModes(
        { filesystem: { update: true, delete: true } },
        { update: false }
      ).filesystem
    ).toEqual({ update: false, delete: true })
  })

  it('keeps file actions across read mode and in saved attributes', () => {
    const filesystem = { update: false, delete: false }

    expect(attributesForPromptMode('plan', { filesystem }).filesystem).toEqual(
      filesystem
    )
    expect(
      attributesForPromptMode('agent', { plan: true, filesystem }).filesystem
    ).toEqual(filesystem)
    expect(modesAttributes({ filesystem })).toEqual(
      expect.objectContaining({ filesystem })
    )
    expect(updateBudgetModes({ filesystem }, undefined)).not.toBeNull()
    expect(
      modesFormValue({ filesystem: { update: false } } as WorkbenchJobModes)
        ?.filesystem
    ).toEqual({ update: false, delete: undefined })
  })

  it('follows the workbench for updates and defaults, but lets jobs turn deletes on', () => {
    expect(defaultFilesystemModes(null)).toEqual({
      update: true,
      delete: false,
    })
    // the workbench sets the default for deletes
    expect(defaultFilesystemModes({ update: false, delete: true })).toEqual({
      update: false,
      delete: true,
    })
    // a job may turn deletes on even when its workbench defaults them off
    expect(
      effectiveFilesystemModes({ delete: true }, { delete: false })
    ).toEqual({ update: true, delete: true })
    // but can't turn on updates its workbench withholds
    expect(
      effectiveFilesystemModes({ update: true }, { update: false })
    ).toEqual({ update: false, delete: false })
    // a job that sets nothing follows the workbench, and isn't customized
    expect(effectiveFilesystemModes(undefined, { delete: true })).toEqual({
      update: true,
      delete: true,
    })
    expect(fileActionsCustomized(undefined, { update: false })).toBe(false)
    expect(
      fileActionsCustomized({ update: false, delete: false }, { update: false })
    ).toBe(false)
    expect(fileActionsCustomized({ delete: true }, { delete: true })).toBe(
      false
    )
    expect(fileActionsCustomized({ delete: false }, { delete: true })).toBe(
      true
    )
    expect(fileActionsCustomized({ delete: true }, { delete: false })).toBe(
      true
    )
  })

  it('keeps the workbench default for the option a job leaves alone', () => {
    expect(
      updateFilesystemModes(null, { update: false }, { delete: true })
        .filesystem
    ).toEqual({ update: false, delete: true })
  })

  it('labels the files pill by what agents can still do', () => {
    expect(fileActionsPillLabel({ update: false, delete: false })).toBe(
      'Files: read only'
    )
    expect(fileActionsPillLabel({ update: false, delete: true })).toBe(
      'Files: deletes only'
    )
    expect(fileActionsPillLabel({ update: true, delete: true })).toBe('Files')
  })
})
