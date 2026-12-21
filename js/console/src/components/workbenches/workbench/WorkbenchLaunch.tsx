import { useWorkbenchDevboxesQuery } from 'generated/graphql'
import { useOutletContext } from 'react-router-dom'
import styled from 'styled-components'
import { isNonNullable } from 'utils/isNonNullable'
import {
  WorkbenchActions,
  WorkbenchOutletContext,
  WorkbenchPageLayout,
} from './Workbench'
import { WorkbenchJobCreateInput } from './WorkbenchJobCreateInput'
import { WorkbenchLaunchDevboxes } from './WorkbenchLaunchDevboxes'
import { WorkbenchLaunchRecentJobs } from './WorkbenchLaunchRecentJobs'
import {
  WORKBENCH_SIDEBAR_WIDTH,
  WorkbenchSidePanel,
} from './WorkbenchSidePanel'

// about 100 characters of the prompt's 14px text per line, inside the box's
// padding: the upper end of comfortable line lengths for reading
const PROMPT_MAX_WIDTH = 880
// the recent jobs (and devboxes) below it
const LISTS_MAX_WIDTH = 1200

// The workbench's default page: its tools, webhooks, chatbots and crons down
// the side, the prompt, and below it the recent jobs, beside the live devbox
// instances when the workbench has a devbox runner bound.
export function WorkbenchLaunch() {
  const { workbenchId, isLoading, openToolsEdit } =
    useOutletContext<WorkbenchOutletContext>()
  const { data: devboxesData } = useWorkbenchDevboxesQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  const hasDevboxRunner =
    !!devboxesData?.workbench?.devboxes?.some(isNonNullable)

  return (
    <WorkbenchPageLayout
      sidebar={{
        kind: 'custom',
        content: (
          <WorkbenchSidePanel
            workbenchId={workbenchId}
            onOpenToolsEdit={openToolsEdit}
          />
        ),
        width: WORKBENCH_SIDEBAR_WIDTH,
      }}
    >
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
        <ListsSC $columns={hasDevboxRunner ? 2 : 1}>
          <WorkbenchLaunchRecentJobs
            workbenchId={workbenchId}
            compact={hasDevboxRunner}
          />
          {hasDevboxRunner && (
            <WorkbenchLaunchDevboxes workbenchId={workbenchId} />
          )}
        </ListsSC>
      </WrapperSC>
    </WorkbenchPageLayout>
  )
}

const WrapperSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flex: 1,
  flexDirection: 'column',
  gap: theme.spacing.xlarge,
  overflow: 'auto',
  padding: theme.spacing.large,
}))

const ActionsSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  alignSelf: 'stretch',
  display: 'flex',
  gap: theme.spacing.small,
  justifyContent: 'flex-end',
}))

// the input renders in a full width wrapper, so the cap goes on this
// container, which the column then centers
const PromptSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  maxWidth: PROMPT_MAX_WIDTH,
  width: '100%',
})

const ListsSC = styled.div<{ $columns: number }>(({ theme, $columns }) => ({
  columnGap: theme.spacing.xlarge,
  display: 'grid',
  gridTemplateColumns: `repeat(${$columns}, minmax(0, 1fr))`,
  maxWidth: LISTS_MAX_WIDTH,
  rowGap: theme.spacing.large,
  width: '100%',
}))
