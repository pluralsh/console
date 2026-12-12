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

func TestResourcesSectionKeepsScratchSpaceOffTmp(t *testing.T) {
	disk := resourcesSection(Resources{CPUs: 2, Memory: 4 << 30})
	if !strings.Contains(disk, "The box's disk is mounted at ~") || !strings.Contains(disk, "not in /tmp") {
		t.Fatalf("section: %q", disk)
	}
	if strings.Contains(disk, "tmpfs") {
		t.Fatalf("a disk backed /tmp is called a tmpfs: %q", disk)
	}
	if mem := resourcesSection(Resources{CPUs: 2, Memory: 4 << 30, TmpInMemory: true}); !strings.Contains(mem, "it's a tmpfs, so everything written there is held in memory") {
		t.Fatalf("tmpfs section: %q", mem)
	}
}

func TestDetectResourcesChecksTmpNotTMPDIR(t *testing.T) {
	want := isTmpfs("/tmp")
	t.Setenv("TMPDIR", t.TempDir())
	if got := DetectResources("").TmpInMemory; got != want {
		t.Fatalf("TmpInMemory = %v with TMPDIR elsewhere, /tmp is tmpfs: %v", got, want)
	}
	if isTmpfs(filepath.Join(t.TempDir(), "missing")) {
		t.Fatal("a missing path is reported as tmpfs")
	}
}

func TestResourcesSectionSaysWhatRunningOutOfMemoryDoes(t *testing.T) {
	uncapped := resourcesSection(Resources{CPUs: 4, Memory: 12 << 30})
	if !strings.Contains(uncapped, "one at a time") || !strings.Contains(uncapped, "kills the whole box") {
		t.Fatalf("uncapped section: %q", uncapped)
	}
	capped := resourcesSection(Resources{CPUs: 4, Memory: 12 << 30, MemoryCap: 10813 << 20})
	if !strings.Contains(capped, "shares a 10.6 GiB memory cap") {
		t.Fatalf("capped section: %q", capped)
	}
	if !strings.Contains(capped, "exit code 137") || strings.Contains(capped, "kills the whole box") {
		t.Fatalf("capped section: %q", capped)
	}
}

func TestDetectResourcesReadsTheWorkloadCap(t *testing.T) {
	root, proc := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(proc, "meminfo"), "MemTotal:       12582912 kB\n")
	if res := detectResources(root, proc, ""); res.MemoryCap != 0 {
		t.Fatalf("no workload cgroup, but cap = %d", res.MemoryCap)
	}
	if err := os.MkdirAll(filepath.Join(root, "devbox", "workload"), 0o755); err != nil {
		t.Fatal(err)
	}
	writeFile(t, filepath.Join(root, "devbox", "workload", "memory.max"), "11338252288\n")
	if res := detectResources(root, proc, ""); res.MemoryCap != 11338252288 {
		t.Fatalf("cap = %d", res.MemoryCap)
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
