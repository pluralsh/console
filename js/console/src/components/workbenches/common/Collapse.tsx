import { ReactNode, useEffect, useState } from 'react'
import styled from 'styled-components'

const DURATION_MS = 200

// Opens and closes its content by sliding its height (a grid row going between
// 0fr and 1fr, so no height needs measuring) and fading it. Closed content
// unmounts once the slide is done; opening mounts it closed, then opens it on
// the next frame so the slide has somewhere to start from.
export function Collapse({
  open,
  children,
}: {
  open: boolean
  children: ReactNode
}) {
  const [mounted, setMounted] = useState(open)
  const [expanded, setExpanded] = useState(open)
  // derived as it changes, rather than in an effect
  if (open && !mounted) setMounted(true)
  if (!open && expanded) setExpanded(false)

  useEffect(() => {
    if (open) {
      const frame = requestAnimationFrame(() => setExpanded(true))
      return () => cancelAnimationFrame(frame)
    }
    const timeout = setTimeout(() => setMounted(false), DURATION_MS)
    return () => clearTimeout(timeout)
  }, [open])

  if (!mounted) return null

  return (
    <CollapseSC
      $expanded={expanded}
      // closing content can't be tabbed into or read out
      inert={!open}
    >
      <div>{children}</div>
    </CollapseSC>
  )
}

const CollapseSC = styled.div<{ $expanded: boolean }>(({ $expanded }) => ({
  display: 'grid',
  gridTemplateRows: $expanded ? '1fr' : '0fr',
  opacity: $expanded ? 1 : 0,
  transition: `grid-template-rows ${DURATION_MS}ms ease, opacity ${DURATION_MS}ms ease`,
  '& > div': { minHeight: 0, overflow: 'hidden' },
  '@media (prefers-reduced-motion: reduce)': { transition: 'none' },
}))
