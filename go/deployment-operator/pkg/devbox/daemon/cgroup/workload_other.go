//go:build !linux

package cgroup

import (
	"errors"
	"os/exec"
)

func supported() bool { return false }

// Apply does nothing off Linux.
func (p *Placement) Apply(*exec.Cmd) {}

func openLeaf(string, Leaf) (*Placement, error) { return nil, errors.New("cgroups need Linux") }

func (p *Placement) close() {}
