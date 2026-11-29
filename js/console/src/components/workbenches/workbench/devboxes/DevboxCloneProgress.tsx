import { ProgressBar } from '@pluralsh/design-system'
import { CaptionP } from 'components/utils/typography/Text'
import styled from 'styled-components'
import { DevboxCloneProgress as Progress } from './devboxIdle'

// a first boot cloning the instance's repositories, which sessions wait for
export function DevboxCloneProgress({ progress }: { progress: Progress }) {
  const { done, total } = progress
  return (
    <WrapperSC role="status">
      <CaptionP $color="text-light">
        Cloning repositories
        {total > 0 && ` · ${Math.min(done, total)} of ${total}`}
      </CaptionP>
      <ProgressBar
        height={4}
        mode={total > 0 ? 'determinate' : 'indeterminate'}
        progress={total > 0 ? done / total : undefined}
      />
      <CaptionP $color="text-xlight">
        You can start a session once they're in place.
      </CaptionP>
    </WrapperSC>
  )
}

const WrapperSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
}))
