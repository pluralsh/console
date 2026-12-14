import { Card, EmptyState, ProgressBar } from '@pluralsh/design-system'
import { Body1P, Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import { formatTokenCount } from 'components/workbenches/common/workbenchUsage'
import {
  TokenBreakdown,
  UsageMetricCard,
} from 'components/workbenches/workbench/job/WorkbenchJobUsage'
import {
  DevboxInstanceFragment,
  DevboxThreadFragment,
  useDevboxInstanceUsageQuery,
} from 'generated/graphql'
import { useMemo } from 'react'
import styled, { useTheme } from 'styled-components'
import { threadTitle } from './devboxThreads'
import {
  contextLevel,
  contextShare,
  formatUsageCost,
  hasUsage,
  instanceUsageRows,
  mergeUsageThreads,
  isSubscriptionBilled,
  percentLabel,
  usageCost,
  usageLevelColor,
  usageTotals,
  UsageThread,
} from './devboxUsage'

const exact = (value: Nullable<number>) =>
  value ? new Intl.NumberFormat('en-US').format(value) : undefined

// the open session's tokens, context and cost, then every session of the
// instance side by side
export function DevboxUsageTab({
  instance,
  thread,
}: {
  instance: DevboxInstanceFragment
  thread: Nullable<DevboxThreadFragment>
}) {
  // the instance's own list leaves out deleted sessions, whose usage still counts
  const { data } = useDevboxInstanceUsageQuery({
    variables: { id: instance.id },
    fetchPolicy: 'cache-and-network',
  })
  const threads = useMemo(
    () =>
      mergeUsageThreads<UsageThread>(
        instance.threads,
        data?.devboxInstance?.usageThreads
      ),
    [instance.threads, data?.devboxInstance?.usageThreads]
  )
  const rows = useMemo(() => instanceUsageRows(threads), [threads])
  const currency =
    thread?.usage?.currency ??
    threads.find((t) => t.usage?.currency)?.usage?.currency

  if (!rows.length && !hasUsage(thread?.usage))
    return (
      <EmptyState
        message="No usage yet"
        description="Tokens and cost show up here once a session has run a turn."
      />
    )

  return (
    <TabSC>
      {thread && <ThreadUsage thread={thread} />}
      {rows.length > 0 && (
        <InstanceUsage
          rows={rows}
          currency={currency}
          selectedId={thread?.id}
        />
      )}
    </TabSC>
  )
}

function ThreadUsage({ thread }: { thread: DevboxThreadFragment }) {
  const theme = useTheme()
  const { usage } = thread
  const share = contextShare(usage)
  const level = contextLevel(usage)
  const cost = formatUsageCost(usageCost(usage), usage?.currency)
  const subscription = isSubscriptionBilled(thread.billing)

  return (
    <SectionSC>
      <div>
        <Body1P>This session</Body1P>
        <CaptionP
          $color="text-xlight"
          css={{
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
          }}
        >
          {threadTitle(thread)}
        </CaptionP>
      </div>
      {hasUsage(usage) ? (
        <>
          <div
            css={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fit, minmax(140px, 1fr))',
              gap: theme.spacing.medium,
            }}
          >
            <UsageMetricCard
              label="Input tokens"
              value={formatTokenCount(usage?.inputTokens)}
              footer={exact(usage?.inputTokens)}
            />
            <UsageMetricCard
              label="Output tokens"
              value={formatTokenCount(usage?.outputTokens)}
              footer={exact(usage?.outputTokens)}
            />
            <UsageMetricCard
              label="Cost"
              value={cost}
              footer={
                cost
                  ? 'As reported by the agent'
                  : subscription
                    ? 'Billed to your subscription'
                    : 'Not reported'
              }
            />
          </div>
          {share != null && (
            <CardSC>
              <RowSC>
                <Body1P>Context window</Body1P>
                <CaptionP $color="text-xlight">
                  {exact(usage?.contextUsed) ?? '0'} of{' '}
                  {exact(usage?.contextSize)} tokens · {percentLabel(share)}
                </CaptionP>
              </RowSC>
              <ProgressBar
                css={{ marginTop: theme.spacing.small }}
                height={8}
                mode="determinate"
                progress={share}
                progressColor={usageLevelColor(theme, level)}
                completeColor={usageLevelColor(theme, level)}
              />
            </CardSC>
          )}
          <TokenBreakdown
            usage={usage}
            subject="session"
          />
        </>
      ) : (
        <CaptionP $color="text-xlight">
          This session hasn't reported any usage yet.
        </CaptionP>
      )}
    </SectionSC>
  )
}

function InstanceUsage({
  rows,
  currency,
  selectedId,
}: {
  rows: ReturnType<typeof instanceUsageRows>
  currency: Nullable<string>
  selectedId: Nullable<string>
}) {
  const totals = usageTotals(rows)
  return (
    <SectionSC>
      <Body1P>This instance</Body1P>
      <CardSC>
        <TableSC>
          <CaptionP $color="text-xlight">Session</CaptionP>
          <CaptionP $color="text-xlight">Tokens</CaptionP>
          <CaptionP $color="text-xlight">Cost</CaptionP>
          {rows.map((row) => {
            const selected = row.id === selectedId
            return (
              <RowCellsSC key={row.id}>
                <CellSC
                  title={row.title}
                  $selected={selected}
                  $depth={row.depth}
                >
                  {row.depth > 0 && '└ '}
                  {row.title}
                  {row.deleted && <DeletedSC> (deleted)</DeletedSC>}
                </CellSC>
                <CellSC $selected={selected}>
                  {row.tokens > 0 ? formatTokenCount(row.tokens) : '–'}
                </CellSC>
                <CellSC $selected={selected}>
                  {formatUsageCost(row.cost, currency) ?? '–'}
                </CellSC>
              </RowCellsSC>
            )
          })}
          <TotalSC>
            <Body2BoldP>Total</Body2BoldP>
            <Body2BoldP>
              {totals.tokens > 0 ? formatTokenCount(totals.tokens) : '–'}
            </Body2BoldP>
            <Body2BoldP>
              {formatUsageCost(totals.cost, currency) ?? '–'}
            </Body2BoldP>
          </TotalSC>
        </TableSC>
        <CaptionP
          $color="text-xlight"
          css={{ marginTop: 12 }}
        >
          Each session shows what its agent reported. Sessions billed to a
          subscription report no cost.
        </CaptionP>
      </CardSC>
    </SectionSC>
  )
}

const DeletedSC = styled.span(({ theme }) => ({
  color: theme.colors['text-xlight'],
}))

const TabSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xlarge,
}))

const SectionSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  minWidth: 0,
}))

const CardSC = styled(Card)(({ theme }) => ({
  padding: `${theme.spacing.medium} ${theme.spacing.large}`,
  backgroundColor:
    theme.mode === 'light'
      ? theme.colors.grey[40]
      : theme.colors['fill-zero-selected'],
}))

const RowSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: theme.spacing.xsmall,
}))

const TableSC = styled.div(({ theme }) => ({
  display: 'grid',
  gridTemplateColumns: 'minmax(0, 1fr) auto auto',
  columnGap: theme.spacing.large,
  rowGap: theme.spacing.xsmall,
  // the header's number columns; rows align their own cells
  '& > p:nth-child(2), & > p:nth-child(3)': { textAlign: 'right' },
}))

// rows lay their cells straight into the table's grid
const RowCellsSC = styled.div({
  display: 'contents',
  '& > :nth-child(n + 2)': { textAlign: 'right' },
})

// the open session's row is bold; subagents indent under their thread
const CellSC = styled.p<{ $selected: boolean; $depth?: number }>(
  ({ theme, $selected, $depth = 0 }) => ({
    ...($selected ? theme.partials.text.body2Bold : theme.partials.text.body2),
    margin: 0,
    paddingLeft: $depth * 16,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
  })
)

const TotalSC = styled(RowCellsSC)(({ theme }) => ({
  '& > *': {
    paddingTop: theme.spacing.xsmall,
    borderTop: theme.borders.default,
  },
}))
