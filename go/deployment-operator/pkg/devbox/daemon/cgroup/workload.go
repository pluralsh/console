package cgroup

import (
	"bytes"
	"context"
	"fmt"
	"log/slog"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

// Placement starts processes in one leaf. A nil Placement starts them where the daemon runs, so callers never need
// to know whether the cap is in place.
type Placement struct {
	fd   int
	leaf Leaf
}

// Workload is the capped tree, set up. A nil Workload has no cap and places nothing.
type Workload struct {
	MemoryMax uint64
	leaves    map[Leaf]*Placement
}

// Leaf is where to start a process of the given kind; nil without a cap.
func (w *Workload) Leaf(l Leaf) *Placement {
	if w == nil {
		return nil
	}
	return w.leaves[l]
}

// Config configures Setup.
type Config struct {
	Root string
	// Exe is the daemon's binary, run through sudo as `cgroup-setup` to build the tree.
	Exe string
	// MemTotal is the guest's memory in bytes, which the limits are a share of.
	MemTotal uint64
	// Run runs a command to completion; the daemon passes proc.Run, which its child reaper coordinates with.
	Run func(*exec.Cmd) error
	Log *slog.Logger
}

const setupTimeout = 15 * time.Second

// Setup builds the capped tree and returns where to start processes, or nil (logged) when the box can't have it:
// not Linux, no cgroup v2 memory controller, no sudo, or a kernel that can't start processes in a group
// (clone3 CLONE_INTO_CGROUP, Linux 5.7). Each leaf is checked by starting a process in it, so a nil-free result
// means spawning there works.
func Setup(ctx context.Context, c Config) *Workload {
	log := c.Log
	if log == nil {
		log = slog.Default()
	}
	if c.Root == "" {
		c.Root = DefaultRoot
	}
	if c.Run == nil {
		c.Run = (*exec.Cmd).Run
	}
	if !supported() {
		return nil
	}
	if c.MemTotal == 0 {
		log.Warn("not capping the workload's memory: the guest's memory is unknown")
		return nil
	}
	max := Limit(c.MemTotal)
	ctx, cancel := context.WithTimeout(ctx, setupTimeout)
	defer cancel()
	var out bytes.Buffer
	cmd := exec.CommandContext(ctx, "sudo", "-n", c.Exe, "cgroup-setup",
		"--root", c.Root,
		"--uid", strconv.Itoa(os.Getuid()), "--gid", strconv.Itoa(os.Getgid()),
		"--daemon-pid", strconv.Itoa(os.Getpid()),
		"--memory-max", strconv.FormatUint(max, 10))
	cmd.Stdout, cmd.Stderr = &out, &out
	if err := c.Run(cmd); err != nil {
		log.Warn("not capping the workload's memory: setting up its cgroup failed", "err", err, "output", strings.TrimSpace(out.String()))
		return nil
	}

	w := &Workload{MemoryMax: max, leaves: map[Leaf]*Placement{}}
	for _, l := range placeable {
		p, err := openLeaf(c.Root, l)
		if err == nil {
			err = probe(ctx, c, p)
		}
		if err != nil {
			w.close()
			log.Warn("not capping the workload's memory: can't start processes in its cgroup", "leaf", l, "err", err)
			return nil
		}
		w.leaves[l] = p
	}
	log.Info("capped the workload's memory", "memoryMax", max, "guestMemory", c.MemTotal)
	return w
}

// probe starts the daemon's own binary (`-version`) in the leaf.
func probe(ctx context.Context, c Config, p *Placement) error {
	cmd := exec.CommandContext(ctx, c.Exe, "-version")
	p.Apply(cmd)
	if err := c.Run(cmd); err != nil {
		return fmt.Errorf("starting a process in %s: %w", p.leaf, err)
	}
	return nil
}

func (w *Workload) close() {
	for _, p := range w.leaves {
		p.close()
	}
	w.leaves = nil
}
