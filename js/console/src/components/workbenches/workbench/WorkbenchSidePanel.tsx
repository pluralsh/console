import { useWorkbenchTriggersSummaryQuery } from 'generated/graphql'
import { useMemo } from 'react'
import { mapExistingNodes } from 'utils/graphql'

// shared by the page sidebars, e.g. monitoring's
export const WORKBENCH_SIDEBAR_WIDTH = 250

// the tools, webhooks, chatbots and crons configured on a workbench
export function useWorkbenchTriggersSummary(workbenchId: string) {
  const { data } = useWorkbenchTriggersSummaryQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })

  const workbench = data?.workbench
  const tools = useMemo(
    () =>
      (workbench?.tools ?? []).filter((t): t is NonNullable<typeof t> => !!t),
    [workbench]
  )
  const crons = useMemo(() => mapExistingNodes(workbench?.crons), [workbench])
  const webhooks = useMemo(
    () => mapExistingNodes(workbench?.webhooks),
    [workbench]
  )
  const chatbots = useMemo(
    () => mapExistingNodes(workbench?.chatbots),
    [workbench]
  )

  return { tools, crons, webhooks, chatbots }
}
