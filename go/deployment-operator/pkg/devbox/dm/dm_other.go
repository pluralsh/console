//go:build !linux

package dm

import "errors"

// Control is an open /dev/mapper/control.
type Control struct{}

func Open(string) (*Control, error) { return nil, errors.New("device-mapper needs Linux") }

func (*Control) Close() error { return nil }

func (*Control) Status(string) (Device, error) { return Device{}, errors.ErrUnsupported }

func (*Control) Create(string, Target) (Device, error) { return Device{}, errors.ErrUnsupported }

func (*Control) Reload(string, Target) error { return errors.ErrUnsupported }

func (*Control) Table(string) (Target, error) { return Target{}, errors.ErrUnsupported }
