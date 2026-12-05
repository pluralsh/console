package cgroup

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"testing"
)

const gib = 1 << 30

func TestLimit(t *testing.T) {
	if max := Limit(12 * gib); max != 10813*mib {
		t.Fatalf("limit for 12 GiB = %d MiB", max/mib)
	}
	if max := Limit(12*gib + 12345); max%mib != 0 {
		t.Fatalf("limit isn't whole MiB: %d", max)
	}
}

// fakeRoot lays out what cgroupfs would show after Prepare's mkdirs: control files appear with their group on the
// real filesystem, and write never creates one.
func fakeRoot(t *testing.T, namespaced bool) string {
	t.Helper()
	root := t.TempDir()
	group := func(dir, controllers string) {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		for name, content := range map[string]string{
			"cgroup.controllers": controllers, "cgroup.subtree_control": "", "cgroup.procs": "", "cgroup.threads": "",
			"memory.high": "max", "memory.max": "max", "memory.oom.group": "0",
		} {
			if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0o644); err != nil {
				t.Fatal(err)
			}
		}
	}
	group(root, "cpuset cpu io memory hugetlb pids rdma")
	if err := os.WriteFile(filepath.Join(root, "cgroup.procs"), []byte("1\n57\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if namespaced {
		if err := os.WriteFile(filepath.Join(root, "cgroup.type"), []byte("domain"), 0o644); err != nil {
			t.Fatal(err)
		}
		group(filepath.Join(root, initGroup), "cpu io memory pids")
	}
	for _, dir := range []string{parent, daemonGroup, workload} {
		group(filepath.Join(root, dir), "cpu io memory pids")
	}
	for _, l := range append(append([]Leaf{}, placeable...), Docker) {
		group(LeafPath(root, l), "cpu io memory pids")
	}
	return root
}

func read(t *testing.T, path string) string {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(raw))
}

func TestPrepareBuildsTheCappedTree(t *testing.T) {
	root := fakeRoot(t, true)
	w := filepath.Join(root, workload)
	if err := os.WriteFile(filepath.Join(w, "memory.high"), []byte("8589934592"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := Prepare(PrepareOptions{Root: root, UID: os.Getuid(), GID: os.Getgid(), DaemonPID: 1, MemoryMax: 9 * gib}); err != nil {
		t.Fatal(err)
	}
	if got := read(t, filepath.Join(w, "memory.high")); got != "max" {
		t.Fatalf("memory.high = %s, want no throttling (it never ends without swap)", got)
	}
	if got := read(t, filepath.Join(w, "memory.max")); got != "9663676416" {
		t.Fatalf("memory.max = %s", got)
	}
	if got := read(t, filepath.Join(w, "memory.oom.group")); got != "0" {
		t.Fatalf("memory.oom.group = %s, want one process killed rather than the workload", got)
	}
	// controllers the tree uses are handed down at every level, and only those the kernel offers
	for _, dir := range []string{root, filepath.Join(root, parent), w, LeafPath(root, Docker)} {
		if got := read(t, filepath.Join(dir, "cgroup.subtree_control")); got != "+cpu +io +memory +pids" {
			t.Fatalf("%s subtree_control = %q", dir, got)
		}
	}
	if got := read(t, filepath.Join(root, daemonGroup, "cgroup.procs")); got != "1" {
		t.Fatalf("daemon group procs = %q", got)
	}
	// a namespaced root's processes leave it before it delegates (the last one written is what a file holds here)
	if got := read(t, filepath.Join(root, initGroup, "cgroup.procs")); got != "57" {
		t.Fatalf("init procs = %q", got)
	}
}

func TestPrepareLeavesAPlainRootAlone(t *testing.T) {
	root := fakeRoot(t, false)
	if err := Prepare(PrepareOptions{Root: root, UID: os.Getuid(), GID: os.Getgid(), MemoryMax: 2 * gib}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(root, initGroup)); !os.IsNotExist(err) {
		t.Fatalf("a real root group keeps its processes, but init/ was made: %v", err)
	}
}

func TestPrepareRefusesBadLimitsAndMissingMemory(t *testing.T) {
	root := fakeRoot(t, false)
	if err := Prepare(PrepareOptions{Root: root}); err == nil {
		t.Fatal("no memory.max was accepted")
	}
	if err := os.WriteFile(filepath.Join(root, "cgroup.controllers"), []byte("cpu pids"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := Prepare(PrepareOptions{Root: root, MemoryMax: 2 * gib}); err == nil || !strings.Contains(err.Error(), "memory") {
		t.Fatalf("a hierarchy without the memory controller = %v", err)
	}
	if err := Prepare(PrepareOptions{Root: t.TempDir(), MemoryMax: 2 * gib}); err == nil {
		t.Fatal("a directory that isn't cgroup v2 was accepted")
	}
}

func TestNilWorkloadPlacesNothing(t *testing.T) {
	var w *Workload
	cmd := exec.Command("true")
	w.Leaf(Agents).Apply(cmd)
	if cmd.SysProcAttr != nil {
		t.Fatalf("an uncapped box changed how processes start: %+v", cmd.SysProcAttr)
	}
}

func TestApplyKeepsOtherAttributes(t *testing.T) {
	cmd := exec.Command("true")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	(&Placement{fd: 42, leaf: Agents}).Apply(cmd)
	if !supported() {
		return
	}
	if !cmd.SysProcAttr.Setpgid || !cmd.SysProcAttr.UseCgroupFD || cmd.SysProcAttr.CgroupFD != 42 {
		t.Fatalf("attrs = %+v", cmd.SysProcAttr)
	}
}

func TestSetupRunsTheRootStepAndChecksEveryLeaf(t *testing.T) {
	if !supported() {
		t.Skip("cgroups need Linux")
	}
	root := fakeRoot(t, false)
	var ran [][]string
	run := func(cmd *exec.Cmd) error {
		ran = append(ran, cmd.Args)
		return nil
	}
	w := Setup(context.Background(), Config{Root: root, Exe: "/usr/local/bin/devbox-daemon", MemTotal: 12 * gib, Run: run})
	if w == nil {
		t.Fatal("no workload")
	}
	defer w.close()
	if len(ran) != 1+len(placeable) {
		t.Fatalf("ran %d commands, want the root step and one probe per leaf: %v", len(ran), ran)
	}
	setup := ran[0]
	if !slices.Equal(setup[:4], []string{"sudo", "-n", "/usr/local/bin/devbox-daemon", "cgroup-setup"}) ||
		!slices.Contains(setup, "--memory-max") || !slices.Contains(setup, "11338252288") {
		t.Fatalf("setup = %v", setup)
	}
	for _, l := range placeable {
		if w.Leaf(l) == nil {
			t.Fatalf("no placement for %s", l)
		}
	}
	if w.Leaf(Docker) != nil {
		t.Fatal("nothing starts directly in docker/")
	}
	if max := Limit(12 * gib); w.MemoryMax != max {
		t.Fatalf("MemoryMax = %d", w.MemoryMax)
	}
}

func TestSetupFallsBackToUncapped(t *testing.T) {
	if !supported() {
		t.Skip("cgroups need Linux")
	}
	root := fakeRoot(t, false)
	fail := func(*exec.Cmd) error { return errors.New("sudo: a password is required") }
	if w := Setup(context.Background(), Config{Root: root, Exe: "x", MemTotal: 12 * gib, Run: fail}); w != nil {
		t.Fatal("a failed root step still capped the box")
	}

	calls := 0
	probeFails := func(*exec.Cmd) error {
		calls++
		if calls > 1 {
			return errors.New("clone3: operation not permitted")
		}
		return nil
	}
	if w := Setup(context.Background(), Config{Root: root, Exe: "x", MemTotal: 12 * gib, Run: probeFails}); w != nil {
		t.Fatal("a leaf processes can't start in was used")
	}
	if w := Setup(context.Background(), Config{Root: root, Exe: "x", Run: probeFails}); w != nil {
		t.Fatal("capped without knowing the guest's memory")
	}
}
