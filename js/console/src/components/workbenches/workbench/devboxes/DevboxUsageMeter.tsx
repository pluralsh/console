import {
  ArrowRightIcon,
  Card,
  ProgressBar,
  Tooltip,
  useFloatingDropdown,
} from '@pluralsh/design-system'
import { Body2BoldP, Body2P, CaptionP } from 'components/utils/typography/Text'
import {
  billedTokenCount,
  formatTokenCount,
} from 'components/workbenches/common/workbenchUsage'
import { WorkbenchPromptPopover } from 'components/workbenches/workbench/WorkbenchPromptModeSelector/WorkbenchPromptModeSelector'
import { DevboxUsageFragment } from 'generated/graphql'
import { ReactNode, useRef, useState } from 'react'
import styled, { useTheme } from 'styled-components'
import { useDevboxPanel } from './DevboxControlPanel'
import {
  contextLevel,
  contextShare,
  formatUsageCost,
  hasUsage,
  isSubscriptionBilled,
  percentLabel,
  usageCost,
  usageLevelColor,
  usageSummary,
} from './devboxUsage'

const POPOVER_WIDTH = 300
const RING_SIZE = 16
const RING_STROKE = 2.5

// how full the thread's context window is, at a glance: hover for the numbers,
// click for tokens and cost, and from there the usage tab for the breakdown
export function DevboxUsageMeter({
  usage,
  billing,
}: {
  usage: Nullable<DevboxUsageFragment>
  billing: Nullable<string>
}) {
  const theme = useTheme()
  const triggerRef = useRef<HTMLButtonElement>(null)
  const [isOpen, setIsOpen] = useState(false)
  const { setTab, setOpen: setPanelOpen } = useDevboxPanel()
  const { floating, triggerRef: mergedTriggerRef } = useFloatingDropdown({
    triggerRef,
    width: POPOVER_WIDTH,
    minWidth: POPOVER_WIDTH,
    minHeight: 0,
    sizeToContent: true,
    placement: 'right',
    // the composer sits at the bottom of the page, so open above it
    flipFallbackStrategy: 'bestFit',
    flipBeforeSize: true,
  })

  const share = contextShare(usage)
  const level = contextLevel(usage)
  const tokens = billedTokenCount(usage)
  const cost = formatUsageCost(usageCost(usage), usage?.currency)
  const subscription = isSubscriptionBilled(billing)
  const summary = usageSummary(usage)

  const button = (
    <MeterButtonSC
      ref={mergedTriggerRef}
      type="button"
      aria-label={`Usage: ${summary}`}
      aria-haspopup="dialog"
      aria-expanded={isOpen}
      $open={isOpen}
      onClick={() => setIsOpen((open) => !open)}
    >
      <UsageRing
        share={share ?? 0}
        color={usageLevelColor(theme, level)}
      />
    </MeterButtonSC>
  )

  return (
    <>
      {isOpen ? (
        button
      ) : (
        <Tooltip
          label={summary}
          placement="top"
        >
          {button}
        </Tooltip>
      )}
      <WorkbenchPromptPopover
        isOpen={isOpen}
        onClose={() => setIsOpen(false)}
        floating={floating}
        style={{ width: POPOVER_WIDTH, minWidth: POPOVER_WIDTH }}
      >
        <Card
          css={{
            width: POPOVER_WIDTH,
            display: 'flex',
            flexDirection: 'column',
            gap: theme.spacing.small,
            padding: theme.spacing.medium,
            background:
              theme.mode === 'light'
                ? theme.colors['fill-zero']
                : theme.colors['fill-one'],
          }}
        >
          <RowSC>
            <CaptionP $color="text-xlight">
              Usage
              {billing
                ? ` · ${subscription ? 'subscription' : 'Plural AI proxy'}`
                : ''}
            </CaptionP>
            <SeeAllSC
              type="button"
              onClick={() => {
                setIsOpen(false)
                setTab('usage')
                setPanelOpen(true)
              }}
            >
              See all
              <ArrowRightIcon size={12} />
            </SeeAllSC>
          </RowSC>
          {hasUsage(usage) ? (
            <>
              {share != null && (
                <div>
                  <RowSC>
                    <Body2P>Context</Body2P>
                    <Body2P $color="text-light">
                      {formatTokenCount(usage?.contextUsed ?? 0)} /{' '}
                      {formatTokenCount(usage?.contextSize)}
                      <PercentSC>{percentLabel(share)}</PercentSC>
                    </Body2P>
                  </RowSC>
                  <ProgressBar
                    css={{ marginTop: theme.spacing.xsmall }}
                    height={4}
                    mode="determinate"
                    progress={share}
                    progressColor={usageLevelColor(theme, level)}
                    completeColor={usageLevelColor(theme, level)}
                  />
                </div>
              )}
              <UsageRow
                label="Tokens"
                value={tokens > 0 ? formatTokenCount(tokens) : '–'}
              />
              {cost ? (
                <UsageRow
                  label="Cost"
                  value={cost}
                />
              ) : (
                <CaptionP $color="text-xlight">
                  {subscription
                    ? 'Billed to your subscription, so no cost is reported.'
                    : 'The agent has not reported a cost.'}
                </CaptionP>
              )}
            </>
          ) : (
            <CaptionP $color="text-xlight">
              No usage reported yet. It shows up after the first turn.
            </CaptionP>
          )}
        </Card>
      </WorkbenchPromptPopover>
    </>
  )
}

function UsageRow({ label, value }: { label: string; value: ReactNode }) {
  return (
    <RowSC>
      <Body2P>{label}</Body2P>
      <Body2BoldP>{value}</Body2BoldP>
    </RowSC>
  )
}

export function UsageRing({ share, color }: { share: number; color: string }) {
  const theme = useTheme()
  const radius = (RING_SIZE - RING_STROKE) / 2
  const circumference = 2 * Math.PI * radius
  const center = RING_SIZE / 2
  return (
    <svg
      aria-hidden
      width={RING_SIZE}
      height={RING_SIZE}
      viewBox={`0 0 ${RING_SIZE} ${RING_SIZE}`}
    >
      <circle
        cx={center}
        cy={center}
        r={radius}
        fill="none"
        stroke={theme.colors['border-input']}
        strokeWidth={RING_STROKE}
      />
      {share > 0 && (
        <circle
          cx={center}
          cy={center}
          r={radius}
          fill="none"
          stroke={color}
          strokeWidth={RING_STROKE}
          strokeLinecap="round"
          strokeDasharray={`${circumference * share} ${circumference}`}
          transform={`rotate(-90 ${center} ${center})`}
        />
      )}
    </svg>
  )
}

const MeterButtonSC = styled.button<{ $open: boolean }>(({ theme, $open }) => ({
  ...theme.partials.reset.button,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  width: 32,
  height: 32,
  borderRadius: theme.borderRadiuses.medium,
  cursor: 'pointer',
  backgroundColor: $open ? theme.colors['fill-zero-hover'] : 'transparent',
  '&:hover': { backgroundColor: theme.colors['fill-zero-hover'] },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

const RowSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: theme.spacing.small,
}))

const PercentSC = styled.span(({ theme }) => ({
  marginLeft: theme.spacing.xsmall,
  color: theme.colors.text,
}))

const SeeAllSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.caption,
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xxsmall,
  cursor: 'pointer',
  color: theme.colors.text,
  '&:hover': { textDecoration: 'underline' },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))
