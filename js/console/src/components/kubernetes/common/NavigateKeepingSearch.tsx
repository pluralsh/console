import { Navigate, useLocation } from 'react-router-dom'

// An index route's redirect to a section's first tab, keeping the query (the
// namespace filter) rather than dropping it. Keyed by the query so that if the
// namespace select rewrites it before this navigation lands, superseding it,
// the redirect runs again instead of leaving the bare section route showing
// an empty page.
export function NavigateKeepingSearch({ to }: { to: string }) {
  const { search } = useLocation()

  return (
    <Navigate
      key={search}
      replace
      to={{ pathname: to, search }}
    />
  )
}
