import {
  Delta,
  useDevboxInstanceStatusDeltaSubscription,
  useDevboxSnapshotDeltaSubscription,
} from 'generated/graphql'
import { DevboxInstanceStatusDeltaDocument } from 'generated/graphql-documents'
import { writeDevboxRows } from './devboxRowOrder'

// instance status changes are normalized into the cache by id; list
// membership (new or removed instances and snapshots) needs a refetch
export function useDevboxWorkbenchDeltas(
  workbenchId: Nullable<string>,
  {
    onInstanceListChange,
    onSnapshotChange,
  }: {
    onInstanceListChange?: () => void
    onSnapshotChange?: () => void
  } = {}
) {
  useDevboxInstanceStatusDeltaSubscription({
    variables: { workbenchId: workbenchId ?? undefined },
    skip: !workbenchId,
    // deltas can arrive out of order: an older one mustn't overwrite the row
    fetchPolicy: 'no-cache',
    onData: ({ client: { cache }, data: { data } }) => {
      writeDevboxRows(
        cache,
        DevboxInstanceStatusDeltaDocument,
        ['devboxInstanceStatusDelta', 'payload'],
        'DevboxInstance',
        [data?.devboxInstanceStatusDelta?.payload]
      )
      const delta = data?.devboxInstanceStatusDelta?.delta
      if (delta && delta !== Delta.Update) onInstanceListChange?.()
    },
  })
  useDevboxSnapshotDeltaSubscription({
    variables: { workbenchId: workbenchId ?? '' },
    skip: !workbenchId,
    onData: () => onSnapshotChange?.(),
  })
}
