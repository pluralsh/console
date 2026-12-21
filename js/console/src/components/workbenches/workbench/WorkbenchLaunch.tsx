import { Flex } from '@pluralsh/design-system'
import { WorkbenchJobCreateInput } from './WorkbenchJobCreateInput'
import { useOutletContext } from 'react-router-dom'
import {
  WorkbenchActions,
  WorkbenchOutletContext,
  WorkbenchPageLayout,
} from './Workbench'
import styled from 'styled-components'

// about 100 characters of the prompt's 14px text per line, inside the box's
// padding: the upper end of comfortable line lengths for reading
const PROMPT_MAX_WIDTH = 880

// just the prompt, centered; recent jobs live in the workbench nav
export function WorkbenchLaunch() {
  const { workbenchId, isLoading } = useOutletContext<WorkbenchOutletContext>()

  return (
    <WorkbenchPageLayout>
      <WrapperSC>
        <ActionsSC>
          <WorkbenchActions />
        </ActionsSC>
        <PromptSC>
          <WorkbenchJobCreateInput
            workbenchId={workbenchId}
            workbenchLoading={isLoading}
            wrapperStyles={{ maxWidth: 'none' }}
          />
        </PromptSC>
      </WrapperSC>
    </WorkbenchPageLayout>
  )
}

const WrapperSC = styled(Flex)(({ theme }) => ({
  alignItems: 'center',
  flex: 1,
  flexDirection: 'column',
  justifyContent: 'center',
  minHeight: 400,
  overflow: 'auto',
  padding: theme.spacing.large,
  position: 'relative',
}))

// the input renders in a full width wrapper, so the cap goes on this
// container, which the column then centers
const PromptSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  maxWidth: PROMPT_MAX_WIDTH,
  width: '100%',
})

// pinned to the viewport's top right, out of the centered prompt's way
const ActionsSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  gap: theme.spacing.small,
  position: 'absolute',
  right: theme.spacing.large,
  top: theme.spacing.large,
}))
