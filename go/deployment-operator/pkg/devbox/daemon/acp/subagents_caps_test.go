package acp

import "testing"

// the native subagent advertisement shares _meta with other client capabilities; replacing it dropped
// terminal_output_delta, and codex-acp then sent no command output at all
func TestAdvertiseNativeSubagentsKeepsMeta(t *testing.T) {
	caps := map[string]any{"_meta": map[string]any{TerminalOutputDeltaCap: true}}
	AdvertiseNativeSubagents(caps)
	meta := Obj(caps, "_meta")
	if !Bool(meta, TerminalOutputDeltaCap) || Obj(Obj(meta, "jetbrains"), "air") == nil {
		t.Fatalf("_meta = %v", meta)
	}
}
