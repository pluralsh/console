import styled from 'styled-components'
import { DevboxChangeStat } from './devboxChanges'

const compact = new Intl.NumberFormat('en-US', {
  notation: 'compact',
  maximumFractionDigits: 1,
})

export const diffStatLabel = ({
  files,
  additions,
  deletions,
}: DevboxChangeStat) =>
  `+${additions} −${deletions} across ${files} ${files === 1 ? 'file' : 'files'}`

// outstanding +/− lines, leaving out a side that's zero
export function DevboxDiffStat({ stat }: { stat: DevboxChangeStat }) {
  if (!stat.files) return null
  return (
    <StatSC aria-label={diffStatLabel(stat)}>
      {!!stat.additions && <AddSC>+{compact.format(stat.additions)}</AddSC>}
      {!!stat.deletions && <DelSC>−{compact.format(stat.deletions)}</DelSC>}
    </StatSC>
  )
}

const StatSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  display: 'inline-flex',
  alignItems: 'center',
  gap: theme.spacing.xxsmall,
  fontVariantNumeric: 'tabular-nums',
}))

const AddSC = styled.span(({ theme }) => ({
  color: theme.colors['text-success'],
}))

const DelSC = styled.span(({ theme }) => ({
  color: theme.colors['text-danger'],
}))
