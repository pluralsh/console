package devboxv1

import "strings"

// AgentRunGitPath is the authenticated, single-repository smart HTTP remote.
const AgentRunGitPath = "/agent-run-git"

func AgentRunGitURL(ep *HarnessEndpoints) string {
	base, ok := strings.CutSuffix(ep.GetDevboxMcpUrl(), "/mcp")
	if !ok || base == "" {
		return ""
	}
	return base + AgentRunGitPath
}
