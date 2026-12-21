import { Flex } from '@pluralsh/design-system'
import { WorkbenchJobCreateInput } from './WorkbenchJobCreateInput'
import { useOutletContext } from 'react-router-dom'
import {
  WorkbenchActions,
  WorkbenchOutletContext,
  WorkbenchPageLayout,
} from './Workbench'
import styled from 'styled-components'

const PROMPT_MAX_WIDTH = 720

// just the prompt, centered; recent jobs live in the workbench nav
export function WorkbenchLaunch() {
  const { workbenchId, isLoading } = useOutletContext<WorkbenchOutletContext>()

  return (
    <WorkbenchPageLayout>
      <WrapperSC>
        <ActionsSC>
          <WorkbenchActions />
        </ActionsSC>
        <WorkbenchJobCreateInput
          workbenchId={workbenchId}
          workbenchLoading={isLoading}
          wrapperStyles={{ maxWidth: PROMPT_MAX_WIDTH }}
        />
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

// pinned to the viewport's top right, out of the centered prompt's way
const ActionsSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  gap: theme.spacing.small,
  position: 'absolute',
  right: theme.spacing.large,
  top: theme.spacing.large,
}))
