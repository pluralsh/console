import { bindingToBindingAttributes } from 'components/utils/bindings'
import type { WorkbenchAttributes } from 'generated/graphql'
import { deepOmitFalsy } from 'utils/graphql'
import { isNonNullable } from 'utils/isNonNullable'
import type { WorkbenchFormState } from './WorkbenchCreateOrEdit'

export function formStateToAttributes(
  state: WorkbenchFormState,
  isCreateMode: boolean
): WorkbenchAttributes {
  const {
    name,
    readBindings,
    writeBindings,
    modes,
    workbenchSkills,
    workbenchKnowledge: _workbenchKnowledge,
    filesystemEnabled: _filesystemEnabled,
    devboxes: _devboxes,
    ...rest
  } = state

  const attrs = deepOmitFalsy(rest)
  // Send cleared lists explicitly on update so the workbench drops the saved values.
  const isCleared = (list: Nullable<unknown[]>) =>
    !isCreateMode && list?.length === 0

  return {
    ...attrs,
    ...(isCleared(rest.toolAssociations) && { toolAssociations: [] }),
    ...(isCleared(rest.skills?.files) && {
      skills: { ...attrs.skills, files: [] },
    }),
    configuration: {
      ...attrs.configuration,
      ...(isCleared(rest.configuration?.coding?.repositories) && {
        coding: { ...attrs.configuration?.coding, repositories: [] },
      }),
      // sent explicitly, since a cleared limit is omitted by deepOmitFalsy and wouldn't reset to the default
      sandbox: { memory: rest.configuration?.sandbox?.memory || null },
    },
    name: name ?? '',
    ...(isCreateMode && {
      workbenchSkills: (workbenchSkills ?? [])
        .filter(isNonNullable)
        .map(({ id: _id, ...skill }) => skill),
    }),
    // Keep explicit mode values so disabling an existing default persists.
    ...(modes ? { modes: modesToAttributes(modes) } : {}),
    ...((!isCreateMode || readBindings.length > 0) && {
      readBindings: readBindings.map(bindingToBindingAttributes),
    }),
    ...((!isCreateMode || writeBindings.length > 0) && {
      writeBindings: writeBindings.map(bindingToBindingAttributes),
    }),
  }
}

function modesToAttributes(
  modes: NonNullable<WorkbenchFormState['modes']>
): NonNullable<WorkbenchAttributes['modes']> {
  return {
    plan: modes.plan ?? false,
    verification: modes.verification ?? false,
    coding: modes.coding ?? null,
    budget: modes.budget ?? null,
    ...(modes.model && { model: modes.model }),
    kubernetes: modes.kubernetes
      ? {
          update: modes.kubernetes.update ?? false,
          delete: modes.kubernetes.delete ?? false,
          exec: modes.kubernetes.exec ?? false,
          drain: modes.kubernetes.drain ?? false,
          requireNamespaces: modes.kubernetes.requireNamespaces ?? [],
          excludeNamespaces: modes.kubernetes.excludeNamespaces ?? [],
        }
      : null,
    filesystem: modes.filesystem
      ? {
          update: modes.filesystem.update ?? true,
          delete: modes.filesystem.delete ?? false,
        }
      : null,
  }
}
