import {
  Checkbox,
  ContainerRuntimeIcon,
  Flex,
  InfoOutlineIcon,
  PrOpenIcon,
  Switch,
  Tooltip,
  WarningShieldIcon,
} from '@pluralsh/design-system'
import { Overline } from 'components/cd/utils/PermissionsModal'
import type { ReactNode } from 'react'
import { Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import {
  FILE_ACTIONS_HINT,
  KUBERNETES_ACTIONS_HINT,
  VERIFICATION_LOOP_HINT,
  VERIFICATION_LOOP_LABEL,
} from './workbenchPromptModes'
import { WorkbenchPromptSupervisionOption } from './WorkbenchPromptSupervisionOption'

export function WorkbenchVerificationLoopControl({
  checked,
  onChange,
  disabled = false,
}: {
  checked: boolean
  onChange: (checked: boolean) => void
  disabled?: boolean
}) {
  return (
    <Flex
      align="center"
      gap="small"
    >
      <Switch
        size="small"
        aria-label={VERIFICATION_LOOP_LABEL}
        checked={checked}
        disabled={disabled}
        onChange={onChange}
      />
      <Body2BoldP>{VERIFICATION_LOOP_LABEL}</Body2BoldP>
      <CaptionP $color="text-xlight">{VERIFICATION_LOOP_HINT}</CaptionP>
      <Tooltip label="Confirms if PR is merged and followup if it didn’t.">
        <InfoOutlineIcon
          size={12}
          color="icon-xlight"
        />
      </Tooltip>
    </Flex>
  )
}

export function WorkbenchCodingSupervisionFields({
  approval,
  babysit,
  review,
  onApprovalChange,
  onBabysitChange,
  onReviewChange,
}: {
  approval: boolean
  babysit: boolean
  review: boolean
  onApprovalChange: (approval: boolean) => void
  onBabysitChange: (babysit: boolean) => void
  onReviewChange: (review: boolean) => void
}) {
  return (
    <>
      <Overline>Supervision</Overline>
      <WorkbenchPromptSupervisionOption
        icon={
          <PrOpenIcon
            size={16}
            color="icon-light"
          />
        }
        label="PR review"
        hint="Allows coding agents to check out an existing pull request branch and publish a structured review."
        checked={review}
        onChange={onReviewChange}
      />
      <WorkbenchPromptSupervisionOption
        icon={
          <WarningShieldIcon
            size={16}
            color="icon-light"
          />
        }
        label="Requires approval"
        hint="Pause for your sign-off before it edits anything or opens a PR."
        checked={approval}
        onChange={onApprovalChange}
      />
      <WorkbenchPromptSupervisionOption
        icon={
          <ContainerRuntimeIcon
            size={16}
            color="icon-light"
          />
        }
        label="Babysit"
        hint="Stays active after opening the PR to monitor review feedback and requested changes, then follows up until it’s ready to merge."
        checked={babysit}
        onChange={onBabysitChange}
      />
    </>
  )
}

export const WORKBENCH_DISABLED_ACTION_HINT =
  "Turned off for this workbench. Enable it in the workbench's modes to turn it on or off for individual jobs."

/** A mode checkbox that explains itself when the workbench withholds the action. */
function ActionCheckbox({
  checked,
  disabled,
  onChange,
  children,
}: {
  checked: boolean
  disabled: boolean
  onChange: (checked: boolean) => void
  children: ReactNode
}) {
  return (
    <Flex
      align="center"
      gap="xsmall"
    >
      <Checkbox
        small
        checked={checked}
        disabled={disabled}
        onChange={(e) => onChange(e.target.checked)}
      >
        {children}
      </Checkbox>
      {disabled && (
        <Tooltip label={WORKBENCH_DISABLED_ACTION_HINT}>
          <InfoOutlineIcon
            size={12}
            color="icon-xlight"
            aria-label={WORKBENCH_DISABLED_ACTION_HINT}
          />
        </Tooltip>
      )}
    </Flex>
  )
}

export function WorkbenchKubernetesMutationFields({
  allowUpdates,
  allowDeletes,
  allowExec,
  allowDrain,
  onAllowUpdatesChange,
  onAllowDeletesChange,
  onAllowExecChange,
  onAllowDrainChange,
  updatesDisabled = false,
  deletesDisabled = false,
  execDisabled = false,
  drainDisabled = false,
}: {
  allowUpdates: boolean
  allowDeletes: boolean
  allowExec: boolean
  allowDrain: boolean
  onAllowUpdatesChange: (checked: boolean) => void
  onAllowDeletesChange: (checked: boolean) => void
  onAllowExecChange: (checked: boolean) => void
  onAllowDrainChange: (checked: boolean) => void
  updatesDisabled?: boolean
  deletesDisabled?: boolean
  execDisabled?: boolean
  drainDisabled?: boolean
}) {
  return (
    <>
      <Overline>Kubernetes actions</Overline>
      <CaptionP $color="text-xlight">{KUBERNETES_ACTIONS_HINT}</CaptionP>
      <Flex
        direction="column"
        gap="xxsmall"
      >
        <ActionCheckbox
          checked={allowUpdates}
          disabled={updatesDisabled}
          onChange={onAllowUpdatesChange}
        >
          Allow updates
        </ActionCheckbox>
        <ActionCheckbox
          checked={allowDeletes}
          disabled={deletesDisabled}
          onChange={onAllowDeletesChange}
        >
          Allow deletes
        </ActionCheckbox>
        <ActionCheckbox
          checked={allowExec}
          disabled={execDisabled}
          onChange={onAllowExecChange}
        >
          Allow command execution
        </ActionCheckbox>
        <ActionCheckbox
          checked={allowDrain}
          disabled={drainDisabled}
          onChange={onAllowDrainChange}
        >
          Allow node drain
        </ActionCheckbox>
      </Flex>
    </>
  )
}

export function WorkbenchFilesystemFields({
  allowUpdates,
  allowDeletes,
  onAllowUpdatesChange,
  onAllowDeletesChange,
  updatesDisabled = false,
}: {
  allowUpdates: boolean
  allowDeletes: boolean
  onAllowUpdatesChange: (checked: boolean) => void
  onAllowDeletesChange: (checked: boolean) => void
  /** Updates are capped by the workbench; deletes never are, jobs may turn them on themselves */
  updatesDisabled?: boolean
}) {
  return (
    <>
      <Overline>File actions</Overline>
      <CaptionP $color="text-xlight">{FILE_ACTIONS_HINT}</CaptionP>
      <Flex
        direction="column"
        gap="xxsmall"
      >
        <ActionCheckbox
          checked={allowUpdates}
          disabled={updatesDisabled}
          onChange={onAllowUpdatesChange}
        >
          Allow updates (create, edit, move and rename files)
        </ActionCheckbox>
        <ActionCheckbox
          checked={allowDeletes}
          disabled={false}
          onChange={onAllowDeletesChange}
        >
          Allow deletes
        </ActionCheckbox>
      </Flex>
    </>
  )
}
