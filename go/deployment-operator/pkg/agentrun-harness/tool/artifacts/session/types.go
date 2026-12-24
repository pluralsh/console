// Package session writes and restores agent session archives: an agent's session directory with a manifest, which
// agent runs upload and devboxes import. It depends on nothing else of the agent-run harness, so devbox-daemon can
// import it without the harness's (and the operator's) dependencies, which would make it a dynamically linked binary.
package session

const (
	SessionTarName  = "agent-session.tar.gz"
	SessionJSONName = "agent-session.json"
)

type SessionSource struct {
	Path         string
	ArchivePath  string
	ExcludeNames []string
}

type SessionManifest struct {
	Version    int             `json:"version"`
	AgentRunID string          `json:"agentRunId"`
	Provider   string          `json:"provider"`
	Repository string          `json:"repository"`
	Branch     string          `json:"branch,omitempty"`
	Session    SessionMetadata `json:"session"`
}

type SessionMetadata struct {
	ID          string `json:"id,omitempty"`
	Path        string `json:"path,omitempty"`
	ArchivePath string `json:"archivePath,omitempty"`
}
