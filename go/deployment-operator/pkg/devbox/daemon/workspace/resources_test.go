package workspace

import (
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func writeFile(t *testing.T, path, data string) {
	t.Helper()
	if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestDetectResourcesPrefersCgroupLimits(t *testing.T) {
	cgroup, proc := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(proc, "meminfo"), "MemTotal:       65536000 kB\nMemFree:        1 kB\n")
	writeFile(t, filepath.Join(cgroup, "cpu.max"), "50000 100000\n")
	writeFile(t, filepath.Join(cgroup, "memory.max"), "4294967296\n")

	res := detectResources(cgroup, proc, t.TempDir())
	if res.CPUs != 0.5 || res.Memory != 4<<30 || res.Disk == 0 {
		t.Fatalf("cgroup limits not applied: %+v", res)
	}

	writeFile(t, filepath.Join(cgroup, "cpu.max"), "max 100000\n")
	writeFile(t, filepath.Join(cgroup, "memory.max"), "max\n")
	res = detectResources(cgroup, proc, "")
	if res.CPUs != float64(runtime.NumCPU()) || res.Memory != 65536000*1024 || res.Disk != 0 {
		t.Fatalf("unlimited cgroup should fall back to the machine: %+v", res)
	}
}

func TestResourcesSection(t *testing.T) {
	got := resourcesSection(Resources{CPUs: 2, Memory: 4 << 30, Disk: 20 << 30})
	if !strings.Contains(got, "This box has 2 CPUs, 4 GiB of memory and a 20 GiB disk for ~.") {
		t.Fatalf("section: %q", got)
	}
	if got := resourcesSection(Resources{CPUs: 1, Memory: 512 << 20}); !strings.Contains(got, "This box has 1 CPU and 512 MiB of memory.") {
		t.Fatalf("partial section: %q", got)
	}
	if got := resourcesSection(Resources{}); got != "" {
		t.Fatalf("unknown resources rendered %q", got)
	}
}

func TestWriteInstructionsIncludesResources(t *testing.T) {
	home := t.TempDir()
	res := Resources{CPUs: 2, Memory: 8 << 30, Disk: 50 << 30}
	m, err := New(Options{Home: home, StateDir: filepath.Join(home, ".plural"), Resources: func() Resources { return res },
		Log: slog.New(slog.NewTextHandler(io.Discard, nil))})
	if err != nil {
		t.Fatal(err)
	}
	read := func() string {
		raw, err := os.ReadFile(filepath.Join(home, "CLAUDE.md"))
		if err != nil {
			t.Fatal(err)
		}
		return string(raw)
	}
	if err := m.WriteInstructions(); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(read(), "2 CPUs, 8 GiB of memory and a 50 GiB disk") {
		t.Fatalf("CLAUDE.md lacks the resources:\n%s", read())
	}

	// a resized box rewrites them on its next boot
	res = Resources{CPUs: 4, Memory: 16 << 30, Disk: 50 << 30}
	if err := m.WriteInstructions(); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(read(), "4 CPUs, 16 GiB of memory") {
		t.Fatalf("resize not reflected:\n%s", read())
	}
}
