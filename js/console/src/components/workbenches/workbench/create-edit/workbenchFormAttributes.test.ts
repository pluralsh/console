import { describe, expect, it } from 'vitest'
import type { WorkbenchFormState } from './WorkbenchCreateOrEdit'
import { formStateToAttributes } from './workbenchFormAttributes'

const clearedForm: WorkbenchFormState = {
  name: 'workbench',
  description: '',
  agentRuntimeId: null,
  repositoryId: null,
  overrideBotUser: false,
  configuration: { coding: { repositories: [] } },
  modes: null,
  budget: null,
  skills: { files: [] },
  toolAssociations: [],
  readBindings: [],
  writeBindings: [],
  workbenchSkills: [],
  workbenchKnowledge: [],
  filesystemEnabled: false,
  devboxes: null,
}

describe('formStateToAttributes', () => {
  it('keeps selected repositories and maps tools and bindings on update', () => {
    const repositories = ['acme/api', 'acme/web']
    const attributes = formStateToAttributes(
      {
        ...clearedForm,
        configuration: { coding: { repositories } },
        skills: { files: ['review.md'] },
        toolAssociations: [{ toolId: 'tool' }],
        readBindings: [{ user: { id: 'user', name: 'A', email: 'a@acme.io' } }],
        writeBindings: [{ id: 'binding', group: { id: 'group', name: 'G' } }],
      },
      false
    )

    expect(attributes).toMatchObject({
      configuration: { coding: { repositories } },
      skills: { files: ['review.md'] },
      toolAssociations: [{ toolId: 'tool' }],
      readBindings: [{ userId: 'user' }],
      writeBindings: [{ id: 'binding', groupId: 'group' }],
    })
  })

  it('sends explicitly cleared lists with their sibling settings on update', () => {
    const ref = { ref: 'main', folder: 'skills' }
    const attributes = formStateToAttributes(
      {
        ...clearedForm,
        configuration: {
          coding: { repositories: [], enableBabysitting: false },
        },
        skills: { files: [], ref },
      },
      false
    )

    expect(attributes).toMatchObject({
      configuration: { coding: { repositories: [], enableBabysitting: false } },
      skills: { files: [], ref },
      toolAssociations: [],
      readBindings: [],
      writeBindings: [],
    })
  })

  it('sends cleared lists even when they are the only nested settings', () => {
    expect(formStateToAttributes(clearedForm, false)).toMatchObject({
      configuration: { coding: { repositories: [] } },
      skills: { files: [] },
    })
  })

  it('omits empty lists on create', () => {
    const created = formStateToAttributes(clearedForm, true)
    expect(created.configuration).not.toHaveProperty('coding')
    expect(created).not.toHaveProperty('skills')
    expect(created).not.toHaveProperty('toolAssociations')
    expect(created).not.toHaveProperty('readBindings')
    expect(created).not.toHaveProperty('writeBindings')
  })

  it('omits unset optional lists on update', () => {
    const attributes = formStateToAttributes(
      {
        ...clearedForm,
        configuration: { coding: { enableBabysitting: true } },
        skills: { ref: { ref: 'main', folder: 'skills' }, files: null },
        toolAssociations: null,
      },
      false
    )

    expect(attributes.configuration?.coding).not.toHaveProperty('repositories')
    expect(attributes.skills).not.toHaveProperty('files')
    expect(attributes).not.toHaveProperty('toolAssociations')
  })
})
