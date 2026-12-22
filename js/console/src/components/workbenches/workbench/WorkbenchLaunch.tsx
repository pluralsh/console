import { useExpandSidebarOnMount } from 'components/layout/Sidebar'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import {
  useWorkbenchDevboxesQuery,
  WorkbenchDevboxesQuery,
} from 'generated/graphql'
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

// the prompt and the recent jobs (and devboxes) below it share one width
const CONTENT_MAX_WIDTH = 1200

// Jobs and devboxes side by side only with a devbox runner attached,
// otherwise jobs alone at full width; loading until that's known, so the
// layout never jumps from one to the other. An error counts as no runner.
export function launchListsLayout(
  data: Nullable<WorkbenchDevboxesQuery>,
  error: unknown
): 'loading' | 'jobs' | 'split' {
  if (!data && !error) return 'loading'
  return data?.workbench?.devboxes?.some(isNonNullable) ? 'split' : 'jobs'
}

// The workbench's default page: its tools, webhooks, chatbots and crons down
// the side, the prompt, and below it the recent jobs, beside the live devbox
// instances when the workbench has a devbox runner bound.
export function WorkbenchLaunch() {
  const { workbenchId, isLoading, openToolsEdit } =
    useOutletContext<WorkbenchOutletContext>()
  const { data: devboxesData, error: devboxesError } =
    useWorkbenchDevboxesQuery({
      variables: { id: workbenchId },
      skip: !workbenchId,
      fetchPolicy: 'cache-and-network',
    })
  const lists = launchListsLayout(devboxesData, devboxesError)
  const hasDevboxRunner = lists === 'split'
  // the workbench's home: back here, its nav in the app sidebar always shows
  // again, however it was left elsewhere
  useExpandSidebarOnMount()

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
        {lists !== 'loading' ? (
          <ListsSC $columns={hasDevboxRunner ? 2 : 1}>
            <WorkbenchLaunchRecentJobs
              workbenchId={workbenchId}
              compact={hasDevboxRunner}
            />
            {hasDevboxRunner && (
              <WorkbenchLaunchDevboxes workbenchId={workbenchId} />
            )}
          </ListsSC>
        ) : (
          <ListsSC $columns={1}>
            <RectangleSkeleton
              $height={240}
              $width="100%"
            />
          </ListsSC>
        )}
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
  maxWidth: CONTENT_MAX_WIDTH,
  width: '100%',
})

const ListsSC = styled.div<{ $columns: number }>(({ theme, $columns }) => ({
  columnGap: theme.spacing.xlarge,
  display: 'grid',
  gridTemplateColumns: `repeat(${$columns}, minmax(0, 1fr))`,
  maxWidth: CONTENT_MAX_WIDTH,
  rowGap: theme.spacing.large,
  width: '100%',
}))
