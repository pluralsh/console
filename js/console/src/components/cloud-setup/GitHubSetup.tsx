import { Navigate } from 'react-router-dom'

// Where the old Plural GitHub app's installs redirected. Onboarding now connects GitHub with the user's own token,
// so a stale install link just lands on Home, where the setup card offers that.
export function GitHubSetup() {
  return (
    <Navigate
      replace
      to="/home"
    />
  )
}
