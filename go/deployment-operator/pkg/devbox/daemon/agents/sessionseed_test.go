package agents

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/pluralsh/console/go/deployment-operator/pkg/agentrun-harness/tool/artifacts"
	devboxv1 "github.com/pluralsh/console/go/deployment-operator/pkg/devbox/api/v1"
)

func TestPlantSessionRestoresClaudeProjects(t *testing.T) {
	extract := t.TempDir()
	project := filepath.Join(extract, "projects", "demo")
	if err := os.MkdirAll(project, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(project, "session.jsonl"), []byte("state"), 0644); err != nil {
		t.Fatal(err)
	}
	home := t.TempDir()

	id, err := PlantSession(context.Background(), home, home, devboxv1.AgentType_AGENT_TYPE_CLAUDE, &artifacts.RestoredSession{
		ExtractDir: extract,
		Manifest: &artifacts.SessionManifest{
			Provider: "claude",
			Session:  artifacts.SessionMetadata{ID: "session-1", ArchivePath: "projects"},
		},
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if id != "session-1" {
		t.Fatalf("session id = %q", id)
	}
	got, err := os.ReadFile(filepath.Join(home, ".claude", "projects", "demo", "session.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "state" {
		t.Fatalf("session contents = %q", got)
	}
}

func TestPlantSessionImportsOpenCodeInsteadOfCopying(t *testing.T) {
	extract := t.TempDir()
	dir := filepath.Join(extract, "opencode")
	if err := os.MkdirAll(dir, 0755); err != nil {
		t.Fatal(err)
	}
	exportPath := filepath.Join(dir, artifacts.SessionJSONName)
	if err := os.WriteFile(exportPath, []byte(`{"id":"oc-1"}`), 0644); err != nil {
		t.Fatal(err)
	}
	home := t.TempDir()
	cwd := filepath.Join(home, "repo")
	if err := os.MkdirAll(cwd, 0755); err != nil {
		t.Fatal(err)
	}

	var name string
	var args []string
	var dirRan string
	_, err := PlantSession(context.Background(), home, cwd, devboxv1.AgentType_AGENT_TYPE_OPENCODE, &artifacts.RestoredSession{
		ExtractDir: extract,
		Manifest: &artifacts.SessionManifest{
			Provider: "opencode",
			Session:  artifacts.SessionMetadata{ID: "oc-1", ArchivePath: "opencode"},
		},
	}, func(_ context.Context, command string, commandArgs []string, workDir string, _ []string) error {
		name, args, dirRan = command, append([]string(nil), commandArgs...), workDir
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if name != "opencode" || len(args) != 2 || args[0] != "import" || args[1] != exportPath {
		t.Fatalf("command = %s %v", name, args)
	}
	if dirRan != cwd {
		t.Fatalf("cwd = %s", dirRan)
	}
	if _, err := os.Stat(filepath.Join(home, ".opencode")); !os.IsNotExist(err) {
		t.Fatalf("opencode session was copied into the home: %v", err)
	}
}

func TestPlantSessionRejectsADifferentProvider(t *testing.T) {
	_, err := PlantSession(context.Background(), t.TempDir(), "", devboxv1.AgentType_AGENT_TYPE_CLAUDE, &artifacts.RestoredSession{
		ExtractDir: t.TempDir(),
		Manifest: &artifacts.SessionManifest{
			Provider: "codex",
			Session:  artifacts.SessionMetadata{ID: "session-1"},
		},
	}, nil)
	if err == nil || !strings.Contains(err.Error(), "codex") {
		t.Fatalf("error = %v", err)
	}
}
