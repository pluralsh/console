//go:build linux

package cgroup

import (
	"os/exec"
	"syscall"
)

func supported() bool { return true }

// Apply makes cmd start in the leaf: clone3 with CLONE_INTO_CGROUP, so the process never runs outside it, and every
// process it forks starts there too. Other SysProcAttr settings (process groups, sessions) are kept.
func (p *Placement) Apply(cmd *exec.Cmd) {
	if p == nil {
		return
	}
	if cmd.SysProcAttr == nil {
		cmd.SysProcAttr = &syscall.SysProcAttr{}
	}
	cmd.SysProcAttr.UseCgroupFD = true
	cmd.SysProcAttr.CgroupFD = p.fd
}

// openLeaf opens the leaf's directory, which CLONE_INTO_CGROUP takes as a file descriptor. It stays open for the
// daemon's life, and close-on-exec keeps it out of what the daemon starts.
func openLeaf(root string, l Leaf) (*Placement, error) {
	fd, err := syscall.Open(LeafPath(root, l), syscall.O_RDONLY|syscall.O_DIRECTORY|syscall.O_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	return &Placement{fd: fd, leaf: l}, nil
}

func (p *Placement) close() {
	if p != nil {
		_ = syscall.Close(p.fd)
	}
}
