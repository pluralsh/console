import { ProgressBar } from '@pluralsh/design-system'
import { CaptionP } from 'components/utils/typography/Text'
import styled from 'styled-components'
import { DevboxHydrationProgress } from './devboxIdle'

const STEPS = {
  cloning: {
    label: 'Cloning repositories',
    hint: "You can start a session once they're in place.",
  },
  reading: {
    label: 'Reading repositories',
    hint: "You can start a session once they're in place.",
  },
  worktrees: {
    label: 'Preparing worktrees',
    hint: 'Each session works in its own worktrees; these let your first one start right away.',
  },
}

// a first boot setting up the instance's repositories, which sessions wait for
export function DevboxCloneProgress({
  progress,
}: {
  progress: DevboxHydrationProgress
}) {
  const { step, done, total } = progress
  const { label, hint } = STEPS[step]
  return (
    <WrapperSC role="status">
      <CaptionP $color="text-light">
        {label}
        {total > 0 && ` · ${Math.min(done, total)} of ${total}`}
      </CaptionP>
      <ProgressBar
        height={4}
        mode={total > 0 ? 'determinate' : 'indeterminate'}
        progress={total > 0 ? done / total : undefined}
      />
      <CaptionP $color="text-xlight">{hint}</CaptionP>
    </WrapperSC>
  )
}

const WrapperSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
}))
