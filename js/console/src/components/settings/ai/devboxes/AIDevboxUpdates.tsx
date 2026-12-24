import { Card } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import {
  forceAfterText,
  updateModeDescription,
  updateModeLabel,
} from 'components/workbenches/workbench/devboxes/devboxUpdates'
import { shortDigest } from 'components/workbenches/workbench/devboxes/DevboxChips'
import { useDevboxUpdatesQuery } from 'generated/graphql'
import { ReactNode } from 'react'
import styled from 'styled-components'
import { isNonNullable } from 'utils/isNonNullable'

// How a box's instances follow its current version. The devbox-gateway applies the runner's update policy on its
// own (spec.instanceUpdatePolicy), so this only shows it: there's nothing to drive from here.
export function AIDevboxUpdates({ devboxId }: { devboxId: string }) {
  const { data, error } = useDevboxUpdatesQuery({
    variables: { id: devboxId },
    fetchPolicy: 'cache-and-network',
  })

  const box = data?.devbox
  if (error && !box) return <GqlError error={error} />
  if (!box) return null

  // an operator from before the runtime sidecar reports neither
  const supported = isNonNullable(box.revision)

  return (
    <Card css={{ padding: 16 }}>
      <GridSC>
        <Prop
          label="Update mode"
          hint={updateModeDescription(box.updateMode)}
        >
          {updateModeLabel(box.updateMode)}
        </Prop>
        <Prop
          label="Forced update"
          hint="How long after a new version an instance still on an older one is restarted, even in use. Its users see when."
        >
          {forceAfterText(box.updateForceAfter)}
        </Prop>
        <Prop
          label="Daemon version"
          hint="Delivered by the deployment operator, next to the box's image."
        >
          {box.daemonVersion ?? '—'}
        </Prop>
        <Prop label="Runtime image">
          <span title={box.runtimeImage ?? undefined}>
            {shortDigest(box.runtimeImage) ?? '—'}
          </span>
        </Prop>
        <Prop
          label="Outdated instances"
          hint="Live instances on an older revision than the box serves: its image, agents, daemon or settings changed."
        >
          {supported ? (box.outdatedInstances ?? 0) : '—'}
        </Prop>
      </GridSC>
      {supported ? (
        <CaptionP
          $color="text-xlight"
          css={{ marginTop: 12 }}
        >
          Set the policy on the DevboxRunner (spec.instanceUpdatePolicy).
        </CaptionP>
      ) : (
        <CaptionP
          $color="text-xlight"
          css={{ marginTop: 12 }}
        >
          This box&apos;s deployment operator doesn&apos;t report template
          revisions yet. Upgrade it to update instances in place.
        </CaptionP>
      )}
    </Card>
  )
}

function Prop({
  label,
  hint,
  children,
}: {
  label: string
  hint?: string
  children: ReactNode
}) {
  return (
    <div>
      <CaptionP $color="text-xlight">{label}</CaptionP>
      <Body2BoldP css={{ wordBreak: 'break-all' }}>{children}</Body2BoldP>
      {hint && <CaptionP $color="text-xlight">{hint}</CaptionP>}
    </div>
  )
}

const GridSC = styled.div(({ theme }) => ({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(220px, 1fr))',
  gap: theme.spacing.medium,
}))
