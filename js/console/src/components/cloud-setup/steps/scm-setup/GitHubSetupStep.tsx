import { ManualSetup } from './ManualGitSetup'

// Onboarding's source control step: the canonical GitHub connection (named plural), created from the user's own
// token. The webhook is the next step.
export function GitHubSetupStep({ onCreated }: { onCreated?: () => void }) {
  return <ManualSetup onCreated={onCreated} />
}
