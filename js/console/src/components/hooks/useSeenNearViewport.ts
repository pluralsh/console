import { useLayoutEffect, useState } from 'react'

// Whether an element has come within `margin` of the viewport yet. It stays
// true once it has, so content rendered on the strength of it isn't torn down
// again on scrolling away (which would move everything below it). Without
// IntersectionObserver (tests, very old browsers) everything counts as seen.
export function useSeenNearViewport(margin = '800px 0px') {
  const [el, setEl] = useState<Element | null>(null)
  const [seen, setSeen] = useState(
    () => typeof IntersectionObserver === 'undefined'
  )

  useLayoutEffect(() => {
    if (!el || seen) return
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries.some((entry) => entry.isIntersecting)) setSeen(true)
      },
      { rootMargin: margin }
    )
    observer.observe(el)
    return () => observer.disconnect()
  }, [el, seen, margin])

  return [setEl, seen] as const
}
