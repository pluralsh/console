import { DevboxInstanceStatus } from 'generated/graphql'
import { useEffect, useRef } from 'react'

// opening a session of a suspended instance resumes it, judged once by its
// status when opened (undefined until it's known), so one the user suspends
// while open stays suspended (presence pings wake an idle suspend). Going back
// to the sessions list closes it, so the next one opened is judged again
export function useResumeOnOpen({
  instanceId,
  open,
  status,
  resume,
}: {
  instanceId: string
  // a session is, rather than the list or board
  open: boolean
  status: Nullable<DevboxInstanceStatus>
  resume: () => void
}) {
  const judged = useRef<string | null>(null)
  useEffect(() => {
    if (!open) {
      judged.current = null
      return
    }
    if (!status || judged.current === instanceId) return
    judged.current = instanceId
    if (status === DevboxInstanceStatus.Suspended) resume()
  }, [instanceId, open, resume, status])
}
