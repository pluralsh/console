// Package cgroup caps the memory of what agents and users run in the box, so a runaway job is throttled and, at
// worst, killed on its own instead of taking the whole box down.
//
// The box is a micro-VM whose memory limit is enforced on the host: a guest that fills its memory (process heaps
// plus page cache) is killed and reverted to its last snapshot, losing running turns, background jobs and
// unanswered questions. Nothing inside the guest pushed back first. With this package the daemon builds, at boot,
//
//	<root>/devbox/            delegated to the dev user
//	├── daemon/               devbox-daemon: never capped, never the OOM victim
//	└── workload/             memory.max below the guest's memory
//	    ├── agents/           agent CLIs, and every command they fork
//	    ├── terminals/        user and ACP terminals
//	    ├── browser/          the sandbox browser
//	    └── docker/           dockerd's containers (--cgroup-parent)
//
// and starts each process directly in its leaf (clone3 CLONE_INTO_CGROUP), so nothing a harness spawns escapes the
// cap without the harness knowing about cgroups: children start in their parent's cgroup. At memory.max the
// kernel first reclaims the workload's page cache, then kills its largest process (memory.oom.group stays 0),
// normally the build or install that ran away rather than an agent CLI.
//
// There's deliberately no memory.high. The guest has no swap, so memory above memory.high that isn't page cache can't
// be reclaimed, and the kernel throttles the process instead of killing it: in a live box a runaway allocator stalled
// between the two limits indefinitely, which an agent sees as a command that hangs rather than one that fails.
// memory.max alone reclaims page cache before it kills, and then kills at once.
//
// Dirty pages on the guest's virtio-fs filesystems are written back slowly and can't be reclaimed until they are, so a
// big write on top of a workload already near the cap can get the writer killed too. Still one process, not the box.
//
// Building the tree needs root (the daemon runs as dev with passwordless sudo): Prepare does it, run through
// `sudo devbox-daemon cgroup-setup`. Afterwards the dev user starts processes in the leaves itself.
package cgroup

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const (
	// DefaultRoot is where the guest mounts cgroup v2.
	DefaultRoot = "/sys/fs/cgroup"

	parent      = "devbox"
	daemonGroup = "devbox/daemon"
	workload    = "devbox/workload"
	initGroup   = "init"

	// MaxPercent of the guest's memory is the workload's memory.max. The rest is the daemon's, the kernel's and
	// headroom for what the host counts on top of the guest's own use.
	MaxPercent = 88

	mib = 1 << 20
)

// Leaf is a group processes start in.
type Leaf string

const (
	Agents    Leaf = "agents"
	Terminals Leaf = "terminals"
	Browser   Leaf = "browser"
	// Docker is dockerd's --cgroup-parent; nothing starts in it directly.
	Docker Leaf = "docker"
)

// placeable are the leaves the dev user starts processes in.
var placeable = []Leaf{Agents, Terminals, Browser}

// DockerParent is dockerd's --cgroup-parent, relative to the cgroup root.
const DockerParent = "/" + workload + "/" + string(Docker)

// WorkloadMemoryMax is the workload's memory.max, for telling agents the cap.
func WorkloadMemoryMax(root string) string { return filepath.Join(root, workload, "memory.max") }

// controllers the tree enables, where the kernel offers them.
var controllers = []string{"cpu", "io", "memory", "pids"}

// Limit is the workload's memory.max for a guest with total bytes of memory, in whole MiB.
func Limit(total uint64) uint64 { return total * MaxPercent / 100 / mib * mib }

// LeafPath is a leaf's directory.
func LeafPath(root string, l Leaf) string { return filepath.Join(root, workload, string(l)) }

// PrepareOptions configure the privileged setup.
type PrepareOptions struct {
	Root string
	// UID and GID own the delegated tree: the dev user.
	UID, GID int
	// DaemonPID moves into devbox/daemon.
	DaemonPID int
	// MemoryMax is the workload's memory.max in bytes.
	MemoryMax uint64
}

// Prepare builds the tree (see the package doc) as root. It's idempotent: the daemon runs it on every start,
// re-execs included, and it reapplies the limits, so a box restored onto a different memory size gets its new cap.
func Prepare(o PrepareOptions) error {
	if o.Root == "" {
		o.Root = DefaultRoot
	}
	if o.MemoryMax == 0 {
		return errors.New("the workload's memory.max is required")
	}
	if _, err := os.Stat(filepath.Join(o.Root, "cgroup.controllers")); err != nil {
		return fmt.Errorf("no cgroup v2 hierarchy at %s: %w", o.Root, err)
	}
	if err := freeRoot(o.Root); err != nil {
		return err
	}
	if err := enable(o.Root); err != nil {
		return err
	}
	for _, dir := range []string{parent, daemonGroup, workload} {
		if err := os.MkdirAll(filepath.Join(o.Root, dir), 0o755); err != nil {
			return err
		}
	}
	if err := enable(filepath.Join(o.Root, parent)); err != nil {
		return err
	}
	if err := enable(filepath.Join(o.Root, workload)); err != nil {
		return err
	}
	for _, l := range append(append([]Leaf{}, placeable...), Docker) {
		if err := os.MkdirAll(LeafPath(o.Root, l), 0o755); err != nil {
			return err
		}
	}
	// dockerd sets each container's limits in a child of this group, so it needs the controllers delegated too
	if err := enable(LeafPath(o.Root, Docker)); err != nil {
		return err
	}
	w := filepath.Join(o.Root, workload)
	// see the package doc: no throttling, which never ends without swap
	if err := write(filepath.Join(w, "memory.high"), "max"); err != nil {
		return err
	}
	if err := write(filepath.Join(w, "memory.max"), strconv.FormatUint(o.MemoryMax, 10)); err != nil {
		return err
	}
	// one process dies at memory.max, never the whole workload
	if err := write(filepath.Join(w, "memory.oom.group"), "0"); err != nil {
		return err
	}
	if o.DaemonPID > 0 {
		if err := write(filepath.Join(o.Root, daemonGroup, "cgroup.procs"), strconv.Itoa(o.DaemonPID)); err != nil {
			return fmt.Errorf("moving the daemon into %s: %w", daemonGroup, err)
		}
	}
	return delegate(o)
}

// freeRoot moves the processes of a namespaced root group into init/: cgroup v2 only lets a group with no processes
// of its own hand controllers to its children, and the guest's root is a namespaced group (it has cgroup.type). It's
// what the box's dockerd launcher does too (as in Docker's dind image), so whichever runs first leaves the same state.
func freeRoot(root string) error {
	if _, err := os.Stat(filepath.Join(root, "cgroup.type")); err != nil {
		return nil
	}
	if err := os.MkdirAll(filepath.Join(root, initGroup), 0o755); err != nil {
		return err
	}
	raw, err := os.ReadFile(filepath.Join(root, "cgroup.procs"))
	if err != nil {
		return err
	}
	for _, pid := range strings.Fields(string(raw)) {
		// a process may exit meanwhile, and kernel threads can't move: neither matters
		_ = write(filepath.Join(root, initGroup, "cgroup.procs"), pid)
	}
	return nil
}

// enable turns on, for a group's children, the controllers it has that the tree uses.
func enable(dir string) error {
	raw, err := os.ReadFile(filepath.Join(dir, "cgroup.controllers"))
	if err != nil {
		return err
	}
	have := map[string]bool{}
	for _, c := range strings.Fields(string(raw)) {
		have[c] = true
	}
	if !have["memory"] {
		return fmt.Errorf("%s has no memory controller", dir)
	}
	var want []string
	for _, c := range controllers {
		if have[c] {
			want = append(want, "+"+c)
		}
	}
	return write(filepath.Join(dir, "cgroup.subtree_control"), strings.Join(want, " "))
}

// delegate hands the dev user what starting processes in the leaves needs (the kernel's cgroup delegation model):
// write access to each leaf's cgroup.procs, and to that of the common ancestor of the daemon's group and the leaves.
// The workload's limits stay root's, so nothing the dev user runs can lift its own cap by accident.
func delegate(o PrepareOptions) error {
	paths := make([]string, 0, 2+3*len(placeable))
	paths = append(paths, filepath.Join(o.Root, parent), filepath.Join(o.Root, parent, "cgroup.procs"))
	for _, l := range placeable {
		dir := LeafPath(o.Root, l)
		paths = append(paths, dir, filepath.Join(dir, "cgroup.procs"), filepath.Join(dir, "cgroup.threads"))
	}
	var errs []error
	for _, p := range paths {
		if err := os.Lchown(p, o.UID, o.GID); err != nil {
			errs = append(errs, err)
		}
	}
	return errors.Join(errs...)
}

// write writes a cgroup control file. cgroupfs files exist once their group does, so it never creates one.
func write(path, value string) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_TRUNC, 0)
	if err != nil {
		return err
	}
	if _, err := f.WriteString(value); err != nil {
		_ = f.Close()
		return fmt.Errorf("writing %q to %s: %w", value, path, err)
	}
	return f.Close()
}
