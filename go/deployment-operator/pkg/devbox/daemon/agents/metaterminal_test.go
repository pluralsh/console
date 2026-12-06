package agents

import (
	"strings"
	"testing"
)

// codex-acp reports a command's output in the tool call's _meta rather than through terminal/create; the transcript
// needs it as the terminal entity the tool call's content names, or the command shows no output.
func TestMetaTerminalOutputBecomesTerminalEntity(t *testing.T) {
	h := newManagerBilling(t, 2, subscription)
	s := h.create(t, "t1")

	h.prompt(t, s, "p1", "meta-terminal")
	eventually(t, "terminal entity", func() bool {
		e := h.entities(s.GetSessionId())["ENTITY_TYPE_TERMINAL/call-cmd"]
		return e != nil && e.GetTerminal().GetExitStatus() != nil
	})

	term := h.entities(s.GetSessionId())["ENTITY_TYPE_TERMINAL/call-cmd"].GetTerminal()
	if term.GetOutput() != "AGENTS.md\nREADME.md\n" {
		t.Fatalf("output = %q", term.GetOutput())
	}
	if term.GetCwd() != "/work" || !strings.Contains(term.GetCommand(), "ls -a") {
		t.Fatalf("terminal = %v", term)
	}
	if term.GetExitStatus().GetExitCode() != 0 {
		t.Fatalf("exit = %v", term.GetExitStatus())
	}
	if h.entities(s.GetSessionId())["ENTITY_TYPE_TOOL_CALL/call-cmd"] == nil {
		t.Fatal("the tool call itself is gone")
	}
}

func TestAppendTerminalOutputKeepsTheTail(t *testing.T) {
	out, trunc := appendTerminalOutput("abc", "def", 4)
	if out != "cdef" || !trunc {
		t.Fatalf("got %q %v", out, trunc)
	}
	// never splits a rune
	out, _ = appendTerminalOutput("", "aé", 1)
	if out != "" {
		t.Fatalf("got %q", out)
	}
	if out, trunc := appendTerminalOutput("a", "b", 10); out != "ab" || trunc {
		t.Fatalf("got %q %v", out, trunc)
	}
}

// terminal_output is the whole output so far, so it replaces what streamed rather than repeating it
func TestMetaTerminalFullOutputReplaces(t *testing.T) {
	h := newManagerBilling(t, 2, subscription)
	s := h.create(t, "t1")

	h.prompt(t, s, "p1", "meta-terminal-full")
	eventually(t, "terminal entity", func() bool {
		e := h.entities(s.GetSessionId())["ENTITY_TYPE_TERMINAL/call-full"]
		return e != nil && e.GetTerminal().GetExitStatus() != nil
	})
	if out := h.entities(s.GetSessionId())["ENTITY_TYPE_TERMINAL/call-full"].GetTerminal().GetOutput(); out != "one\ntwo\n" {
		t.Fatalf("output = %q", out)
	}
}
