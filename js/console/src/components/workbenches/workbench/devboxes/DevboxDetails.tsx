import { Callout, Chip, Flex } from '@pluralsh/design-system'
import {
  Body2BoldP,
  CaptionP,
  Subtitle1H1,
} from 'components/utils/typography/Text'
import { DevboxFragment } from 'generated/graphql'
import { ReactNode } from 'react'
import styled from 'styled-components'
import { fromNow } from 'utils/datetime'
import { isNonNullable } from 'utils/isNonNullable'
import { DevboxStatusChip, shortDigest } from './DevboxChips'
import { devboxSizing } from './devboxSizing'

// the box's name and status, then what it runs on
export function DevboxSummary({ box }: { box: DevboxFragment }) {
  return (
    <Flex
      direction="column"
      gap="small"
    >
      <Flex
        gap="small"
        align="center"
      >
        <Subtitle1H1>{box.name}</Subtitle1H1>
        <DevboxStatusChip status={box.status} />
        {box.browser && <Chip size="small">browser</Chip>}
      </Flex>
      <DevboxPropsGridSC>
        <DevboxProp label="Cluster">{box.cluster?.name ?? '—'}</DevboxProp>
        <DevboxProp label="Image">{box.image ?? '—'}</DevboxProp>
        <DevboxProp label="Image digest">
          <span title={box.resolvedImage ?? undefined}>
            {shortDigest(box.resolvedImage) ?? '—'}
          </span>
        </DevboxProp>
        <DevboxProp label="Template revision">
          {box.templateRevision ?? '—'}
        </DevboxProp>
        <DevboxProp label="Max instances">
          {box.maxInstances ?? 'unlimited'}
        </DevboxProp>
        <DevboxProp label="Last heartbeat">
          {box.lastHeartbeatAt ? fromNow(box.lastHeartbeatAt) : 'never'}
        </DevboxProp>
        <DevboxProp label="Resources">
          {devboxSizing(box.resources) ?? 'default'}
        </DevboxProp>
      </DevboxPropsGridSC>
    </Flex>
  )
}

export function DevboxProp({
  label,
  children,
}: {
  label: string
  children: ReactNode
}) {
  return (
    <div>
      <CaptionP $color="text-xlight">{label}</CaptionP>
      <Body2BoldP css={{ overflowWrap: 'anywhere' }}>{children}</Body2BoldP>
    </div>
  )
}

const IMAGE_OUTDATED = 'ImageOutdated'

// conditions that name a problem, so they're healthy when false
const PROBLEM_WHEN_TRUE = new Set([IMAGE_OUTDATED, 'Draining'])

// what's wrong with the box, in plain words
export function DevboxConditions({ box }: { box: DevboxFragment }) {
  const failing = (box.conditions ?? [])
    .filter(isNonNullable)
    .filter((c) =>
      PROBLEM_WHEN_TRUE.has(c.type) ? c.status === 'True' : c.status !== 'True'
    )
  if (!failing.length) return null
  return (
    <Flex
      direction="column"
      gap="xsmall"
    >
      {failing.map((c) => (
        <Callout
          key={c.type}
          severity="warning"
          title={
            c.type === IMAGE_OUTDATED
              ? 'Base image is outdated'
              : c.reason
                ? `${c.type}: ${c.reason}`
                : c.type
          }
        >
          {c.message}
          {c.type === IMAGE_OUTDATED &&
            ' Rebuild the image on the new devbox base image.'}
        </Callout>
      ))}
    </Flex>
  )
}

export const DevboxPropsGridSC = styled.div(({ theme }) => ({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(min(220px, 45%), 1fr))',
  gap: theme.spacing.medium,
}))
